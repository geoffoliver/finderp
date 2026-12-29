import AppKit
import FinderpCore
import FinderpSkin

/// A borderless window that draws its own frame and does what a titled window
/// would otherwise do for us.
final class ClassicWindow: NSWindow {
    private let look: SkinAppearance
    private let frameView: ClassicFrameView
    private let canResize: Bool
    private var userFrame: CGRect?
    private var expandedHeight: CGFloat?

    /// The size that would show all the contents, for the zoom box.
    var idealContentSize: (() -> CGSize)?
    var onShadeChange: (() -> Void)?

    var isShaded: Bool { expandedHeight != nil }
    var shadedHeight: CGFloat { look.skin.metrics.titleBarHeight }
    /// The frame this window has, or would have, when not shaded.
    var expandedFrame: CGRect { expandedHeight.map { WindowGeometry.unshaded(frame, height: $0) } ?? frame }
    /// Where the contents go, measured from the top left.
    var contentArea: CGRect { frameView.contentArea }

    init(frame: CGRect, content: NSView, appearance look: SkinAppearance, resizable: Bool = true) {
        self.look = look
        canResize = resizable
        frameView = ClassicFrameView(content: content, look: look, resizable: resizable)
        super.init(contentRect: frame, styleMask: [.borderless, .closable, .miniaturizable], backing: .buffered, defer: false)
        if resizable { styleMask.insert(.resizable) }
        isReleasedWhenClosed = false
        hasShadow = true
        // The skins are light, whatever the Mac is set to.
        appearance = NSAppearance(named: .aqua)
        collectionBehavior = [.managed, .participatesInCycle, .fullScreenNone]
        minSize = CGSize(width: 180, height: 120)
        contentView = frameView
        setFrame(frame, display: false)
    }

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

    // MARK: Shade

    func setShaded(_ shaded: Bool) {
        guard shaded != isShaded else { return }
        if shaded {
            let full = frame
            expandedHeight = full.height
            styleMask.remove(.resizable)
            frameView.isShaded = true
            setFrame(WindowGeometry.shaded(full, height: shadedHeight), display: true)
        } else {
            let full = expandedFrame
            expandedHeight = nil
            setFrame(full, display: false)
            frameView.isShaded = false
            if canResize { styleMask.insert(.resizable) }
            frameView.needsLayout = true
            displayIfNeeded()
        }
        invalidateShadow()
        onShadeChange?()
    }

    @objc func toggleShade(_ sender: Any?) { setShaded(!isShaded) }

    // MARK: Standard commands

    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }

    override func performZoom(_ sender: Any?) { zoom(sender) }

    override func zoom(_ sender: Any?) {
        guard canResize else { return }
        setShaded(false)
        guard let ideal = idealContentSize?(), let screen = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let m = look.skin.metrics
        let size = CGSize(width: ideal.width + 2 * m.border, height: ideal.height + m.titleBarHeight + m.border)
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
        case #selector(performClose(_:)), #selector(performMiniaturize(_:)): return true
        case #selector(performZoom(_:)): return canResize
        case #selector(toggleShade(_:)):
            item.title = isShaded ? "Expand Window" : "Collapse Window"
            return true
        default: return super.validateMenuItem(item)
        }
    }
}

/// Draws the window's frame and handles its title bar.
final class ClassicFrameView: NSView {
    private let content: NSView
    private let look: SkinAppearance
    private let boxes: [TitleBarBox: TitleBarBoxView]
    private let growBox: GrowBoxView?
    private var observer: (any NSObjectProtocol)?

    var isShaded = false {
        didSet {
            content.isHidden = isShaded
            growBox?.isHidden = isShaded
            needsDisplay = true
        }
    }

    init(content: NSView, look: SkinAppearance, resizable: Bool) {
        self.content = content
        self.look = look
        let kinds: [TitleBarBox] = resizable ? [.close, .zoom, .collapse] : [.close, .collapse]
        boxes = Dictionary(uniqueKeysWithValues: kinds.map { ($0, TitleBarBoxView(kind: $0, look: look)) })
        growBox = resizable ? GrowBoxView(look: look) : nil
        super.init(frame: .zero)
        addSubview(content)
        if let growBox { addSubview(growBox) }
        boxes.values.forEach(addSubview)
        observer = NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private var isActive: Bool { window?.isMainWindow == true || window?.isKeyWindow == true }
    private var titleBar: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: look.skin.metrics.titleBarHeight) }

    var contentArea: CGRect {
        let m = look.skin.metrics
        return CGRect(x: m.border, y: m.titleBarHeight, width: max(0, bounds.width - 2 * m.border),
                      height: max(0, bounds.height - m.titleBarHeight - m.border))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        activityChanged()
    }

    func activityChanged() {
        needsDisplay = true
        boxes.values.forEach { $0.isHidden = !isActive }
        growBox?.isActive = isActive
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let m = look.skin.metrics, y = floor((m.titleBarHeight - m.boxSize) / 2)
        func place(_ box: TitleBarBox, x: CGFloat) {
            boxes[box]?.frame = CGRect(x: x, y: y, width: m.boxSize, height: m.boxSize).insetBy(dx: -2, dy: 0)
        }
        place(.close, x: m.boxInset)
        place(.collapse, x: bounds.width - m.boxInset - m.boxSize)
        place(.zoom, x: bounds.width - m.boxInset - 2 * m.boxSize - 4)
        // A shaded window leaves its contents alone, so nothing is squashed.
        guard !isShaded else { return }
        content.frame = contentArea
        let grow = m.scrollerWidth
        growBox?.frame = CGRect(x: contentArea.maxX - grow, y: contentArea.maxY - grow, width: grow, height: grow)
    }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawFrame(bounds, active: isActive)
        let m = look.skin.metrics
        let right = CGFloat(boxes.count - 1) * (m.boxSize + 4) + m.boxInset + 4
        let left = m.boxInset + m.boxSize + 6
        guard bounds.width - right > left else { return }
        look.skin.drawTitle(window?.title ?? "", in: titleBar, between: left...(bounds.width - right), font: look.font(.system), active: isActive)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard titleBar.contains(convert(event.locationInWindow, from: nil)) else { return }
        if event.clickCount == 2 {
            (window as? ClassicWindow)?.toggleShade(nil)
        } else {
            window?.performDrag(with: event)
        }
    }
}

/// A close, zoom or collapse box.
final class TitleBarBoxView: NSView {
    private let kind: TitleBarBox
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
        // A small margin keeps the title bar's ridges off the box.
        NSColor(deviceWhite: 0.8, alpha: 1).setFill()
        bounds.fill()
        look.skin.drawBox(kind, in: bounds.insetBy(dx: 2, dy: 0), pressed: isPressed)
    }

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

final class GrowBoxView: NSView {
    private let look: SkinAppearance
    var isActive = false { didSet { needsDisplay = true } }

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) { look.skin.drawGrowBox(in: bounds, active: isActive) }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = window.frame, from = NSEvent.mouseLocation
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let now = NSEvent.mouseLocation
            window.setFrame(WindowGeometry.resized(start, dx: now.x - from.x, dy: now.y - from.y, minimum: window.minSize), display: true)
        }
    }
}
