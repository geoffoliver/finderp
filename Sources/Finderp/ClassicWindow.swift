import AppKit
import FinderpCore
import FinderpSkin

/// A borderless window that draws its own frame and does what a titled window
/// would otherwise do for us.
class ClassicWindow: NSWindow {
    private let look: SkinAppearance
    private let frameView: ClassicFrameView
    private var userFrame: CGRect?
    private var expandedHeight: CGFloat?

    /// The size that would show all the contents, for the zoom box.
    var idealContentSize: (() -> CGSize)?
    var onShadeChange: (() -> Void)?
    /// The small icon beside the title, and the menu for Command-clicking it.
    var titleIcon: NSImage? { didSet { frameView.needsDisplay = true } }
    var titleMenu: (() -> NSMenu)?
    /// Whether double-clicking the title bar collapses the window.
    var collapsesOnDoubleClick: () -> Bool = { true }
    weak var undoHandler: (any WindowUndoHandler)?
    var looksActive: Bool { isMainWindow || isKeyWindow }

    var isShaded: Bool { expandedHeight != nil }
    var shadedHeight: CGFloat { look.skin.metrics.titleBarHeight + look.skin.metrics.shadow }
    /// The frame this window has, or would have, when not shaded.
    var expandedFrame: CGRect { expandedHeight.map { WindowGeometry.unshaded(frame, height: $0) } ?? frame }
    /// Where the contents go, measured from the top left.
    var contentArea: CGRect { frameView.contentArea }

    init(frame: CGRect, content: NSView, appearance look: SkinAppearance) {
        self.look = look
        frameView = ClassicFrameView(content: content, look: look)
        super.init(contentRect: frame, styleMask: [.borderless, .closable, .miniaturizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // The skin draws its own hard shadow, inside the window.
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        // The skins are light, whatever the Mac is set to.
        appearance = NSAppearance(named: .aqua)
        collectionBehavior = [.managed, .participatesInCycle, .fullScreenNone]
        minSize = CGSize(width: 180, height: 120)
        contentView = frameView
        setFrame(frame, display: false)
    }

    /// The style mask leaves this out because macOS would then cover the corners
    /// of the title bar, boxes included. `ClassicFrameView` resizes instead.
    override var isResizable: Bool { !isShaded }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var title: String {
        didSet {
            frameView.needsDisplay = true
            if isVisible { NSApp.changeWindowsItem(self, title: title, filename: false) }
        }
    }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .standardWindow }
    override func accessibilityTitle() -> String? { title }

    override func becomeKey() { super.becomeKey(); frameView.activityChanged() }
    override func resignKey() { super.resignKey(); frameView.activityChanged() }
    override func becomeMain() { super.becomeMain(); frameView.activityChanged() }
    override func resignMain() { super.resignMain(); frameView.activityChanged() }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        // Borderless windows are not added to the Window menu for us.
        if place != .out { NSApp.addWindowsItem(self, title: title, filename: false) }
    }

    /// Shows something else in the same window.
    func replaceContent(_ view: NSView) { frameView.replaceContent(view) }

    /// The same window, drawn by another skin or with other fonts.
    fileprivate func appearanceChanged() {
        if isShaded { setFrame(WindowGeometry.shaded(frame, height: shadedHeight), display: true) }
        invalidateCursorRects(for: frameView)
    }

    // MARK: Shade

    func setShaded(_ shaded: Bool) {
        guard shaded != isShaded else { return }
        if shaded {
            let full = frame
            expandedHeight = full.height
            frameView.isShaded = true
            setFrame(WindowGeometry.shaded(full, height: shadedHeight), display: true)
        } else {
            let full = expandedFrame
            expandedHeight = nil
            setFrame(full, display: false)
            frameView.isShaded = false
            frameView.needsLayout = true
            displayIfNeeded()
        }
        onShadeChange?()
    }

    @objc func toggleShade(_ sender: Any?) { setShaded(!isShaded) }

    /// Resizes until the mouse button is let go.
    func dragEdges(_ edges: WindowGeometry.Edges) {
        let start = frame, from = NSEvent.mouseLocation
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let now = NSEvent.mouseLocation
            setFrame(WindowGeometry.resized(start, dx: now.x - from.x, dy: now.y - from.y, edges: edges, minimum: minSize), display: true)
        }
    }

    // MARK: Undo

    /// Text being edited has an undo of its own. Everything else is about files.
    private var textUndo: UndoManager?? { (firstResponder as? NSTextView).map(\.undoManager) }

    @objc func undo(_ sender: Any?) { if let textUndo { textUndo?.undo() } else { undoHandler?.undoFiles() } }
    @objc func redo(_ sender: Any?) { if let textUndo { textUndo?.redo() } else { undoHandler?.redoFiles() } }

    // MARK: Standard commands

    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }

    override func performZoom(_ sender: Any?) { zoom(sender) }

    override func zoom(_ sender: Any?) {
        setShaded(false)
        guard let ideal = idealContentSize?(), let screen = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let m = look.skin.metrics
        let size = CGSize(width: ideal.width + 2 * m.border + m.shadow, height: ideal.height + m.titleBarHeight + m.border + m.shadow)
        let zoomed = WindowGeometry.zoomed(frame, ideal: size, minimum: minSize, screen: screen)
        if frame == zoomed {
            if let userFrame { setFrame(userFrame, display: true) }
        } else {
            userFrame = frame
            setFrame(zoomed, display: true)
        }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(performClose(_:)), #selector(performMiniaturize(_:)), #selector(performZoom(_:)): return true
        case #selector(undo(_:)):
            if let textUndo {
                item.title = textUndo?.undoMenuItemTitle ?? "Undo"
                return textUndo?.canUndo ?? false
            }
            item.title = undoHandler?.undoTitle ?? "Undo"
            return undoHandler?.canUndo ?? false
        case #selector(redo(_:)):
            if let textUndo {
                item.title = textUndo?.redoMenuItemTitle ?? "Redo"
                return textUndo?.canRedo ?? false
            }
            item.title = undoHandler?.redoTitle ?? "Redo"
            return undoHandler?.canRedo ?? false
        case #selector(toggleShade(_:)):
            item.title = isShaded ? "Expand Window" : "Collapse Window"
            return true
        default: return super.validateMenuItem(item)
        }
    }
}

/// Undoes changes to files when a window is asked to undo.
@MainActor
protocol WindowUndoHandler: AnyObject {
    var undoTitle: String? { get }
    var redoTitle: String? { get }
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    func undoFiles()
    func redoFiles()
}

/// A view that looks different in an inactive window.
@MainActor
protocol ActivityDependent: NSView {}

extension NSView {
    var isInActiveWindow: Bool { (window as? ClassicWindow)?.looksActive ?? false }
}

/// Draws the window's frame and handles its title bar.
final class ClassicFrameView: NSView {
    private var content: NSView
    private let look: SkinAppearance
    private let boxes: [TitleBarBox: TitleBarBoxView]
    private let growBox: GrowBoxView
    private var observer: (any NSObjectProtocol)?

    var isShaded = false {
        didSet {
            content.isHidden = isShaded
            growBox.isHidden = isShaded
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    init(content: NSView, look: SkinAppearance) {
        self.content = content
        self.look = look
        boxes = Dictionary(uniqueKeysWithValues: TitleBarBox.allCases.map { ($0, TitleBarBoxView(kind: $0, look: look)) })
        growBox = GrowBoxView(look: look)
        super.init(frame: .zero)
        addSubview(content)
        addSubview(growBox)
        boxes.values.forEach(addSubview)
        observer = NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appearanceChanged() }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func appearanceChanged() {
        needsLayout = true
        activityChanged()
        boxes.values.forEach { $0.needsDisplay = true }
        (window as? ClassicWindow)?.appearanceChanged()
    }

    func replaceContent(_ view: NSView) {
        content.removeFromSuperview()
        content = view
        content.isHidden = isShaded
        content.frame = contentArea
        addSubview(content, positioned: .below, relativeTo: growBox)
        needsLayout = true
    }

    override var isFlipped: Bool { true }

    /// The window without its shadow.
    private var frameRect: CGRect {
        let shadow = look.skin.metrics.shadow
        return CGRect(x: 0, y: 0, width: max(0, bounds.width - shadow), height: max(0, bounds.height - shadow))
    }
    private var titleBar: CGRect { CGRect(x: 0, y: 0, width: frameRect.width, height: look.skin.metrics.titleBarHeight) }

    var contentArea: CGRect {
        let m = look.skin.metrics
        return CGRect(x: m.border, y: m.titleBarHeight, width: max(0, frameRect.width - 2 * m.border),
                      height: max(0, frameRect.height - m.titleBarHeight - m.border))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        activityChanged()
    }

    func activityChanged() {
        needsDisplay = true
        boxes.forEach { $1.isHidden = !isInActiveWindow || !look.skin.boxes.contains($0) }
        func refresh(_ view: NSView) {
            if view is any ActivityDependent { view.needsDisplay = true }
            view.subviews.forEach(refresh)
        }
        refresh(self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
        needsDisplay = true
    }

    private func boxFrame(_ box: TitleBarBox) -> CGRect {
        let m = look.skin.metrics
        guard let place = look.skin.boxes.filter({ $0 != .close }).firstIndex(of: box) ?? (box == .close ? 0 : nil) else { return .zero }
        let x = box == .close ? m.boxInset : frameRect.width - m.boxInset - m.boxSize - CGFloat(place) * (m.boxSize + 3)
        return CGRect(x: x, y: floor((m.titleBarHeight - m.boxSize) / 2), width: m.boxSize, height: m.boxSize)
    }

    /// The part of the title bar between the boxes, or nil if there is none.
    private var ridges: ClosedRange<CGFloat>? {
        let left = boxFrame(.close).maxX + 4, right = boxFrame(.zoom).minX - 4
        return left < right ? left...right : nil
    }

    override func layout() {
        super.layout()
        for (kind, box) in boxes { box.frame = boxFrame(kind) }
        // A shaded window leaves its contents alone, so nothing is squashed.
        guard !isShaded else { return }
        content.frame = contentArea
        // Can reach past the contents, over the window's inner edge.
        let corner = look.skin.metrics.scrollerWidth, reach = look.skin.metrics.growReach
        growBox.frame = CGRect(x: contentArea.maxX - corner, y: contentArea.maxY - corner, width: corner + reach, height: corner + reach)
    }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawFrame(frameRect, active: isInActiveWindow)
        guard let ridges, let window = window as? ClassicWindow else { return }
        look.skin.drawTitle(window.title, icon: window.titleIcon, in: titleBar, ridges: ridges, font: look.font(.system), active: isInActiveWindow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Resizing

    /// Which edges a drag from here would move. The title bar has none.
    func edges(at point: CGPoint) -> WindowGeometry.Edges {
        let m = look.skin.metrics, corner: CGFloat = 16
        guard !isShaded, bounds.contains(point), point.y >= m.titleBarHeight, !contentArea.contains(point) else { return [] }
        var edges: WindowGeometry.Edges = []
        let low = point.y >= bounds.maxY - corner
        if point.x < (low ? corner : m.border) { edges.insert(.left) }
        if point.x >= bounds.maxX - (low ? corner : m.border + m.shadow) { edges.insert(.right) }
        if point.y >= contentArea.maxY || low && !edges.isEmpty { edges.insert(.bottom) }
        return edges
    }

    override func resetCursorRects() {
        guard !isShaded else { return }
        let area = contentArea, corner: CGFloat = 16, side = max(0, bounds.maxY - corner - area.minY)
        let low = bounds.maxY - corner
        addCursorRect(CGRect(x: 0, y: area.minY, width: area.minX, height: side), cursor: .frameResize(position: .left, directions: .all))
        addCursorRect(CGRect(x: area.maxX, y: area.minY, width: bounds.maxX - area.maxX, height: side), cursor: .frameResize(position: .right, directions: .all))
        addCursorRect(CGRect(x: corner, y: area.maxY, width: max(0, bounds.width - 2 * corner), height: bounds.maxY - area.maxY), cursor: .frameResize(position: .bottom, directions: .all))
        for rect in [CGRect(x: 0, y: low, width: area.minX, height: corner), CGRect(x: 0, y: area.maxY, width: corner, height: bounds.maxY - area.maxY)] {
            addCursorRect(rect, cursor: .frameResize(position: .bottomLeft, directions: .all))
        }
        // The grow box covers most of the other corner.
        for rect in [CGRect(x: area.maxX, y: low, width: bounds.maxX - area.maxX, height: corner), CGRect(x: bounds.maxX - corner, y: area.maxY, width: corner, height: bounds.maxY - area.maxY)] {
            addCursorRect(rect, cursor: .frameResize(position: .bottomRight, directions: .all))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), edges = edges(at: point)
        if !edges.isEmpty { (window as? ClassicWindow)?.dragEdges(edges); return }
        guard titleBar.contains(point), let window = window as? ClassicWindow else { return }
        if event.modifierFlags.contains(.command) {
            showTitleMenu(at: point)
        } else if event.clickCount == 2 {
            if window.collapsesOnDoubleClick() { window.toggleShade(nil) }
        } else {
            window.performDrag(with: event)
        }
    }

    private func showTitleMenu(at point: CGPoint) {
        guard let window = window as? ClassicWindow, let menu = window.titleMenu?(), let ridges else { return }
        let title = look.skin.titleLayout(window.title, hasIcon: window.titleIcon != nil, in: titleBar, ridges: ridges, font: look.font(.system))
        guard title.clear.contains(point) else { return }
        // The first item, this folder, covers the title.
        menu.popUp(positioning: menu.items.first, at: CGPoint(x: title.clear.minX, y: 0), in: self)
    }
}

/// A close, zoom or collapse box.
final class TitleBarBoxView: NSView {
    let kind: TitleBarBox
    private let look: SkinAppearance
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }

    init(kind: TitleBarBox, look: SkinAppearance) {
        self.kind = kind
        self.look = look
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let label = switch kind { case .close: "Close"; case .zoom: "Zoom"; case .collapse: "Collapse" }
        setAccessibilityLabel(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawBox(kind, in: bounds, pressed: isPressed)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                isPressed = false
                if inside { perform() }
                return
            }
            isPressed = inside
        }
    }

    override func accessibilityPerformPress() -> Bool { perform(); return true }

    private func perform() {
        guard let window = window as? ClassicWindow else { return }
        switch kind {
        case .close: window.performClose(nil)
        case .zoom: window.performZoom(nil)
        case .collapse: window.toggleShade(nil)
        }
    }
}

final class GrowBoxView: NSView, ActivityDependent {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) { look.skin.drawGrowBox(in: bounds, active: isInActiveWindow) }

    override func mouseDown(with event: NSEvent) {
        (window as? ClassicWindow)?.dragEdges([.right, .bottom])
    }
}
