import AppKit
import FinderpSkin

/// Edits one name in place, inside an icon view or a list.
@MainActor
final class Renamer {
    /// The item being renamed, if any.
    private(set) var url: URL?
    /// Called with the new name when it should be used. It differs from the old one.
    var onRename: ((URL, String) -> Void)?
    /// Called when editing starts or stops, to hide or show the name underneath.
    var onChange: (() -> Void)?
    /// How long to wait after a click on a name, in case it becomes a double click.
    var clickDelay = NSEvent.doubleClickInterval
    /// Called after a click on a selected item's name, if nothing else happened meanwhile.
    var onNameClick: ((URL) -> Void)?

    private let look: SkinAppearance
    private var editor: NameEditor?
    private var original = ""
    private var waitingClick: Task<Void, Never>?

    init(look: SkinAppearance) { self.look = look }

    func nameClicked(_ url: URL) {
        cancelClick()
        waitingClick = Task { [weak self, clickDelay] in
            try? await Task.sleep(for: .seconds(clickDelay))
            // A menu may have been opened meanwhile.
            if !Task.isCancelled, RunLoop.main.currentMode != .eventTracking { self?.onNameClick?(url) }
        }
    }

    func cancelClick() {
        waitingClick?.cancel()
        waitingClick = nil
    }

    /// `place` is where the item's name goes in `view`, which must be a flipped document view.
    func begin(_ url: URL, typed: String?, in view: NSView, centered: Bool, place: CGRect) {
        end(commit: true)
        guard let window = view.window else { return }
        self.url = url
        original = url.nameWithoutDisk
        let editor = NameEditor(text: typed ?? original, look: look, centered: centered, place: place)
        self.editor = editor
        editor.onEnd = { [weak self, weak editor] commit, byKey in
            if let self, let editor, editor === self.editor { finish(commit: commit, refocus: byKey) }
        }
        view.addSubview(editor)
        editor.fit()
        view.scrollToVisible(editor.frame)
        window.makeFirstResponder(editor.field)
        editor.field.currentEditor()?.selectedRange = Self.initialSelection(editor.field.stringValue, isFolder: url.hasDirectoryPath && url.pathExtension != "app")
        onChange?()
    }

    /// Call after the contents change. Leave out `place` if the item has gone.
    func reposition(_ place: CGRect?) {
        guard let editor else { return }
        guard let place else { return end(commit: false) }
        editor.place = place
        editor.fit()
    }

    func end(commit: Bool) {
        cancelClick()
        if editor != nil { finish(commit: commit, refocus: true) }
    }

    private func finish(commit: Bool, refocus: Bool) {
        guard let editor, let url else { return }
        let text = editor.field.stringValue
        self.editor = nil
        self.url = nil
        if refocus { editor.window?.makeFirstResponder(editor.superview) }
        editor.alphaValue = 0
        // The window may be partway through moving the focus out of it.
        DispatchQueue.main.async { editor.removeFromSuperview() }
        onChange?()
        // An empty name means a change of mind.
        if commit, !text.isEmpty, text != original { onRename?(url, text) }
    }

    /// Everything before the extension, which is usually the part to change.
    private static func initialSelection(_ name: String, isFolder: Bool) -> NSRange {
        let whole = name as NSString, base = whole.deletingPathExtension as NSString
        return NSRange(location: 0, length: isFolder || base.length == 0 ? whole.length : base.length)
    }
}

/// A white box with a black edge, as in Mac OS 9, that grows with the name.
final class NameEditor: NSView, NSTextFieldDelegate {
    let field: NSTextField = NameField()
    var place: CGRect
    /// `byKey` is false when something else took the focus.
    var onEnd: ((_ commit: Bool, _ byKey: Bool) -> Void)?

    private let centered: Bool
    private static let margin = CGSize(width: 1, height: 1)

    init(text: String, look: SkinAppearance, centered: Bool, place: CGRect) {
        self.centered = centered
        self.place = place
        super.init(frame: .zero)
        field.font = look.font(.views).font
        field.stringValue = text
        field.alignment = centered ? .center : .left
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.textColor = look.skin.palette.text
        field.delegate = self
        field.setAccessibilityLabel("Name")
        addSubview(field)
        // Rows added to a list later must not cover it.
        wantsLayer = true
        layer?.zPosition = 1000
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    /// Sizes the box to the text, staying inside the view as far as possible.
    func fit() {
        guard let superview else { return }
        let text = (field.stringValue as NSString).size(withAttributes: [.font: field.font as Any]).width
        // The cell keeps 2 points free at each side, and the caret needs room.
        let room = superview.visibleRect.width - 4, width = min(max(24, ceil(text) + 10), max(24, room))
        let height = ceil(field.cell?.cellSize.height ?? 14) + 2 * Self.margin.height
        var x = centered ? floor(place.midX - width / 2) : place.minX - 4
        x = max(superview.bounds.minX, min(x, superview.bounds.maxX - width))
        frame = CGRect(x: x, y: floor(place.midY - height / 2), width: width, height: height)
        field.frame = bounds.insetBy(dx: Self.margin.width, dy: Self.margin.height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor.black.setFill()
        bounds.frame(withWidth: 1)
    }

    func controlTextDidChange(_ notification: Notification) { fit() }
    func controlTextDidEndEditing(_ notification: Notification) { onEnd?(true, false) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): onEnd?(true, true)
        case #selector(NSResponder.cancelOperation(_:)): onEnd?(false, true)
        default: return false
        }
        return true
    }
}

/// Keeps keys that edit text away from menu commands with the same shortcut.
private final class NameField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = currentEditor(), window?.firstResponder === editor else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .control])
        let isEditingKey = event.specialKey.map { [.delete, .backspace, .deleteForward, .upArrow, .downArrow, .leftArrow, .rightArrow].contains($0) } ?? false
        guard modifiers.isEmpty || isEditingKey else { return super.performKeyEquivalent(with: event) }
        editor.keyDown(with: event)
        return true
    }
}
