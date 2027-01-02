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
    /// Whether something is being dragged over the folder. Shows on a tab.
    var isDropTarget = false { didSet { if isDropTarget != oldValue, popUp != nil { frameView.needsDisplay = true } } }
    /// Whether double-clicking the title bar collapses the window.
    var collapsesOnDoubleClick: () -> Bool = { true }
    /// Takes what is dropped on a pop-up window's tab.
    weak var drop: DropHandler?
    weak var undoHandler: (any WindowUndoHandler)?
    var looksActive: Bool { isMainWindow || isKeyWindow }

    /// Whether this was active before the click, rather than because of it.
    func wasActive(before event: NSEvent) -> Bool { activeSince.map { $0 < event.timestamp } ?? false }
    /// When it became active, on the clock that events use.
    private var activeSince: TimeInterval?
    private func activityChanged(isActive: Bool) {
        activeSince = isActive ? activeSince ?? ProcessInfo.processInfo.systemUptime : nil
        frameView.activityChanged()
    }

    /// How this stands at the bottom of the screen with a tab, or nil for an ordinary window.
    private(set) var popUp: PopUpPlace?
    /// Where a pop-up window goes when it becomes an ordinary one.
    private var ordinaryFrame: CGRect?
    /// How much of an open pop-up window is below the screen, after its tab was pulled part of the way up.
    private var hidden: CGFloat = 0
    private var titleDrag: Task<Void, Never>?
    /// Replaced in tests.
    var isMouseDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }

    /// Whether only the title bar or tab shows.
    var isShaded: Bool { popUp.map { !$0.isOpen } ?? (expandedHeight != nil) }
    var shadedHeight: CGFloat { look.skin.metrics.titleBarHeight + look.skin.metrics.shadow }
    /// The frame this window has, or would have, when not shaded.
    var expandedFrame: CGRect {
        if let popUp { return geometry(of: popUp, isOpen: true).frame }
        return expandedHeight.map { WindowGeometry.unshaded(frame, height: $0) } ?? frame
    }
    /// The frame this has, or would have, as an ordinary window.
    var ordinaryPlace: CGRect { popUp == nil ? expandedFrame : ordinaryFrame ?? frame }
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
    override var isResizable: Bool { !isShaded && popUp == nil }

    private var tiling: Task<Void, Never>?
    /// Lets macOS fit the window to half the screen, and so on, which it does
    /// only for windows with this in their style. It goes again soon afterwards.
    func allowTiling(while isWanted: @escaping () -> Bool = { false }) {
        guard isResizable else { return }
        styleMask.insert(.resizable)
        tiling?.cancel()
        tiling = Task { [weak self] in
            while isWanted(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            // The window takes a moment to get there.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.endTiling() }
        }
    }
    private func endTiling() {
        tiling?.cancel()
        tiling = nil
        if styleMask.contains(.resizable) { styleMask.remove(.resizable) }
    }
    /// A command was chosen in the Window menu, by mouse or keyboard.
    fileprivate func windowMenuUsed() { if looksActive { allowTiling() } }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var title: String {
        didSet {
            frameView.needsDisplay = true
            if popUp != nil { standAtBottom() }
            if isVisible { NSApp.changeWindowsItem(self, title: title, filename: false) }
        }
    }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .standardWindow }
    override func accessibilityTitle() -> String? { title }

    override func becomeKey() { super.becomeKey(); activityChanged(isActive: true) }
    override func resignKey() { super.resignKey(); activityChanged(isActive: looksActive) }
    override func becomeMain() { super.becomeMain(); activityChanged(isActive: true) }
    override func resignMain() { super.resignMain(); activityChanged(isActive: looksActive) }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        // Borderless windows are not added to the Window menu for us.
        if place != .out { NSApp.addWindowsItem(self, title: title, filename: false) }
    }

    /// Shows something else in the same window.
    func replaceContent(_ view: NSView) { frameView.replaceContent(view) }

    /// The same window, drawn by another skin or with other fonts.
    fileprivate func appearanceChanged() {
        if popUp != nil { standAtBottom() } else if isShaded { setFrame(WindowGeometry.shaded(frame, height: shadedHeight), display: true) }
        invalidateCursorRects(for: frameView)
    }

    // MARK: Shade

    func setShaded(_ shaded: Bool) {
        guard shaded != isShaded else { return }
        // Nothing to hear when a window comes back already collapsed.
        let message = isVisible ? ShadeMessage.contents(window: windowNumber, shaded: shaded) : nil
        if let message { ShadeMessage.send?(.willChange, message) }
        defer { if let message { ShadeMessage.send?(.changed, message) } }
        endTiling()
        if popUp != nil {
            popUp?.isOpen = !shaded
            hidden = 0
            standAtBottom()
        } else if shaded {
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

    // MARK: Pop-up windows

    /// The tab, on the screen. Empty for an ordinary window.
    var tabFrame: CGRect {
        popUp == nil ? .zero : convertToScreen(frameView.convert(frameView.tab, to: nil))
    }

    private func geometry(of place: PopUpPlace, isOpen: Bool) -> WindowGeometry.PopUp {
        let m = look.skin.metrics, shape = m.popUp, screens = NSScreen.screens.map(\.frame)
        // The screen it was on, or else the first.
        let screen = screens.first { $0.minY == place.bottom && $0.minX <= place.tabX && place.tabX < $0.maxX } ?? screens.first ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let size = CGSize(width: place.content.width + 2 * shape.border + m.shadow, height: place.content.height + shape.top + shape.bottom)
        let tab = CGSize(width: min(wantedTabWidth, size.width - 2 * shape.tabInset, screen.width / 2), height: shape.tabHeight)
        return WindowGeometry.popUp(tabX: place.tabX, tab: tab, inset: shape.tabInset, offset: place.tabOffset, window: size, isOpen: isOpen, screen: screen)
    }

    /// With its shadow, if there is room.
    private var wantedTabWidth: CGFloat {
        min(300, look.skin.popUpTabWidth(title, hasIcon: titleIcon != nil, font: look.font(.system)) + look.skin.metrics.shadow)
    }

    /// Puts a pop-up window, or its tab, where it belongs.
    fileprivate func standAtBottom() {
        guard let popUp else { return }
        let place = geometry(of: popUp, isOpen: popUp.isOpen), m = look.skin.metrics
        let width = geometry(of: popUp, isOpen: false).frame.width - m.shadow
        frameView.tab = CGRect(x: place.tabOffset, y: 0, width: width, height: m.popUp.tabHeight)
        setFrame(popUp.isOpen ? place.frame.offsetBy(dx: 0, dy: -hidden) : place.frame, display: false)
        frameView.isShaded = !popUp.isOpen
        frameView.needsLayout = true
        displayIfNeeded()
    }

    /// Where there are other tabs along the bottom of a screen.
    private func takenTabs(on screen: CGRect) -> [ClosedRange<CGFloat>] {
        NSApp.windows.compactMap { $0 as? ClassicWindow }.filter { $0 !== self && $0.isVisible && $0.popUp?.bottom == screen.minY }
            .map { $0.tabFrame.minX...$0.tabFrame.maxX + look.skin.metrics.shadow }
    }

    /// The left end of the first free place for a tab on this window's screen.
    private var freeTabX: CGFloat {
        let screen = (screen ?? NSScreen.screens.first)?.frame ?? frame
        return WindowGeometry.freeTabX(width: wantedTabWidth, taken: takenTabs(on: screen), screen: screen, inset: look.skin.metrics.popUp.tabInset)
    }

    /// `old` is where to go back to as an ordinary window, if not where it is now.
    func becomePopUp(_ place: PopUpPlace, from old: CGRect? = nil, hidden: CGFloat = 0) {
        endTiling()
        if popUp == nil {
            ordinaryFrame = old ?? expandedFrame
            expandedHeight = nil
        }
        popUp = place
        self.hidden = hidden
        standAtBottom()
        frameView.formChanged()
        onShadeChange?()
    }

    /// An open pop-up window closes when another of Finderp's windows is chosen.
    fileprivate func anotherBecameActive() { if popUp?.isOpen == true { setShaded(true) } }

    /// Turns into a pop-up window with contents of the same size.
    func becomePopUp() {
        guard popUp == nil else { return }
        setShaded(false)
        let from = frame, bottom = (screen ?? NSScreen.screens.first)?.frame.minY ?? 0
        becomePopUp(PopUpPlace(tabX: freeTabX, bottom: bottom, content: contentArea.size, isOpen: true))
        zoom(from: from)
    }

    /// The size of an ordinary window with these contents.
    private func ordinarySize(_ content: CGSize) -> CGSize {
        let m = look.skin.metrics
        return CGSize(width: content.width + 2 * m.border + m.shadow, height: content.height + m.titleBarHeight + m.border + m.shadow)
    }

    /// Goes back to where it was, or to where it was dropped.
    func becomeOrdinary(at dropped: (left: CGFloat, top: CGFloat)? = nil) {
        guard let popUp else { return }
        let from = frame, old = ordinaryFrame ?? frame, size = ordinarySize(popUp.content)
        self.popUp = nil
        hidden = 0
        ordinaryFrame = nil
        frameView.tab = .zero
        frameView.isShaded = false
        let new = CGRect(x: dropped?.left ?? old.minX, y: (dropped?.top ?? old.maxY) - size.height, width: size.width, height: size.height)
        // It may be put down behind the Dock.
        let screens = NSScreen.screens.map { dropped == nil ? $0.visibleFrame : $0.frame }
        setFrame(WindowGeometry.reachable(new, titleHeight: look.skin.metrics.titleBarHeight, screens: screens), display: false)
        frameView.formChanged()
        displayIfNeeded()
        onShadeChange?()
        if dropped == nil { zoom(from: from) }
    }

    /// Outlines fly from where the window was.
    private func zoom(from old: CGRect) {
        guard isVisible else { return }
        alphaValue = 0
        ZoomRects.run(icon: old, window: frame) { [weak self] in self?.alphaValue = 1 }
    }

    // MARK: Dragging to and from the bottom of the screen

    private func screenFrame(at point: CGPoint) -> CGRect {
        // The top row of a screen counts as part of it.
        let screens = NSScreen.screens.map(\.frame)
        return screens.first { $0.minX <= point.x && point.x < $0.maxX && $0.minY <= point.y && point.y <= $0.maxY } ?? (screen ?? NSScreen.screens.first)?.frame ?? frame
    }

    /// Whether the pointer has moved too far for a click.
    private static func isDrag(_ from: CGPoint, _ to: CGPoint) -> Bool { max(abs(to.x - from.x), abs(to.y - from.y)) > 3 }

    /// Clicks the tab if the button is let go on it, and otherwise drags it with an outline.
    func pressTab(_ event: NSEvent, clicked: (NSEvent) -> Bool) {
        guard let popUp else { return }
        let from = convertPoint(toScreen: event.locationInWindow), open = geometry(of: popUp, isOpen: true), outline = OutlineWindow()
        // The click that makes an open one active does no more than that.
        let clicks = !popUp.isOpen || wasActive(before: event)
        var drag: PopUpDrag?
        defer { outline.orderOut(nil) }
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let now = convertPoint(toScreen: next.locationInWindow), screen = screenFrame(at: now), isLast = next.type == .leftMouseUp
            if drag == nil, Self.isDrag(from, now) {
                drag = PopUpDrag(left: open.frame.minX, top: frame.maxY, pointer: from, tabOffset: open.tabOffset, tabHeight: look.skin.metrics.popUp.tabHeight,
                                 height: open.frame.height, screen: screenFrame(at: from), isWindow: false)
            }
            guard let shape = drag?.move(to: now, screen: screen) else {
                if isLast, clicks, clicked(next) { toggleShade(nil) }
                if isLast { return }
                continue
            }
            let place = PopUpPlace(tabX: popUp.tabX, bottom: screen.minY, content: popUp.content, isOpen: true, tabOffset: open.tabOffset)
            if isLast { return drop(shape, place) }
            outline.show(lines(of: shape, place, on: screen))
        }
    }

    /// macOS moves the window. This only watches for it to reach the bottom of
    /// the screen, where it takes the shape of a tab.
    func followTitleDrag(from pointer: CGPoint) {
        let before = expandedFrame, m = look.skin.metrics
        allowTiling(while: isMouseDown)
        var drag = PopUpDrag(left: frame.minX, top: frame.maxY, pointer: pointer, tabOffset: m.popUp.tabInset, tabHeight: m.popUp.tabHeight,
                             height: before.height, screen: screenFrame(at: pointer), isWindow: true)
        titleDrag?.cancel()
        titleDrag = Task { [weak self] in
            let outline = OutlineWindow()
            var tab: (shape: PopUpDrag.Shape, place: PopUpPlace)?
            // Clicking the title of a window that is already low is not a drag.
            while let self, !Task.isCancelled, isVisible, isMouseDown(), !Self.isDrag(pointer, mouseLocation()) { try? await Task.sleep(for: .milliseconds(10)) }
            while let self, !Task.isCancelled, isVisible, isMouseDown() {
                let now = mouseLocation(), screen = screenFrame(at: now), shape = drag.move(to: now, screen: screen)
                if case .closed = shape {
                    // Not the size it began with, as macOS may have taken it out of a tile.
                    let full = expandedFrame.size
                    let content = CGSize(width: full.width - 2 * m.border - m.shadow, height: full.height - m.titleBarHeight - m.border - m.shadow)
                    let place = PopUpPlace(tabX: 0, bottom: screen.minY, content: content, isOpen: true)
                    tab = (shape, place)
                    alphaValue = 0
                    outline.show(lines(of: shape, place, on: screen))
                } else if tab != nil {
                    tab = nil
                    alphaValue = 1
                    outline.orderOut(nil)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            // Lets macOS finish moving the window.
            if tab != nil { try? await Task.sleep(for: .milliseconds(50)) }
            outline.orderOut(nil)
            guard let self else { return }
            if let tab, isVisible, !Task.isCancelled { drop(tab.shape, tab.place, from: before) }
            alphaValue = 1
        }
    }

    /// Leaves the window as its outline showed it.
    private func drop(_ shape: PopUpDrag.Shape, _ place: PopUpPlace, from old: CGRect? = nil) {
        let screen = screenFrame(at: CGPoint(x: frame.midX, y: place.bottom)), wasOpen = !isShaded || popUp == nil
        func free(_ x: CGFloat) -> CGFloat {
            let on = NSScreen.screens.map(\.frame).first { $0.minY == place.bottom && $0.minX <= x && x < $0.maxX } ?? screen
            return WindowGeometry.nearestTabX(x, width: wantedTabWidth, taken: takenTabs(on: on), screen: on, inset: look.skin.metrics.popUp.tabInset)
        }
        var place = place
        switch shape {
        case .window(let left, let top): becomeOrdinary(at: (left, top))
        case .raised(let tabX, let height):
            place.tabX = free(tabX)
            becomePopUp(place, hidden: geometry(of: place, isOpen: true).frame.height - height)
        case .closed(let tabX):
            place.tabX = free(tabX)
            place.isOpen = false
            becomePopUp(place, from: old)
            guard wasOpen else { return }
            NSApp.orderedWindows.lazy.compactMap { $0 as? ClassicWindow }.first { $0 !== self && $0.isVisible && $0.popUp == nil }?.makeKey()
        }
    }

    /// What to draw during a drag. Nothing shows on a screen below this one.
    private func lines(of shape: PopUpDrag.Shape, _ place: PopUpPlace, on screen: CGRect) -> [CGRect] {
        var place = place, shown = look.skin.metrics.popUp.tabHeight
        switch shape {
        case .window(let left, let top):
            let size = ordinarySize(place.content)
            return WindowGeometry.outline(CGRect(x: left, y: top - size.height, width: size.width, height: size.height))
        case .closed(let tabX): place.tabX = tabX
        case .raised(let tabX, let height): (place.tabX, shown) = (tabX, height)
        }
        let whole = geometry(of: place, isOpen: true)
        return lines(of: whole, hidden: whole.frame.height - shown, on: screen)
    }

    private func lines(of place: WindowGeometry.PopUp, hidden: CGFloat, on screen: CGRect, more: (CGRect) -> [CGRect] = { _ in [] }) -> [CGRect] {
        let shadow = look.skin.metrics.shadow, frame = place.frame.offsetBy(dx: 0, dy: -hidden)
        let body = CGRect(x: frame.minX, y: frame.minY, width: frame.width - shadow, height: frame.height)
        let tab = CGSize(width: min(wantedTabWidth - shadow, body.width - place.tabOffset), height: look.skin.metrics.popUp.tabHeight)
        return (WindowGeometry.popUpOutline(body, tabOffset: place.tabOffset, tab: tab) + more(body)).map { $0.intersection(screen) }.filter { !$0.isEmpty }
    }

    enum Grip { case left, right }

    /// Resizes a pop-up window with an outline, until the button is let go.
    func dragGrip(_ grip: Grip, _ event: NSEvent) {
        guard let popUp, popUp.isOpen else { return }
        let from = convertPoint(toScreen: event.locationInWindow), start = geometry(of: popUp, isOpen: true), outline = OutlineWindow()
        let m = look.skin.metrics, shape = m.popUp, screen = screenFrame(at: CGPoint(x: tabFrame.midX, y: popUp.bottom))
        defer { outline.orderOut(nil) }
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let now = convertPoint(toScreen: next.locationInWindow), moved = CGPoint(x: now.x - from.x, y: now.y - from.y)
            let new = WindowGeometry.gripped(start.frame, tabOffset: start.tabOffset, tabWidth: tabFrame.width + m.shadow, inset: shape.tabInset,
                                             dx: moved.x, dy: moved.y, left: grip == .left, minimum: minSize, screen: screen)
            // The strip stays in reach.
            let below = min(hidden, new.frame.height - 60)
            if next.type == .leftMouseUp {
                guard moved != .zero else { return }
                let content = CGSize(width: new.frame.width - 2 * shape.border - m.shadow, height: new.frame.height - shape.top - shape.bottom)
                return becomePopUp(PopUpPlace(tabX: new.tabX, bottom: popUp.bottom, content: content, isOpen: true, tabOffset: new.tabOffset), hidden: below)
            }
            outline.show(lines(of: new, hidden: below, on: screen) { body in
                // The contents, with the strip, the grips and the scroll bars.
                let inside = CGRect(x: body.minX + shape.border, y: body.minY, width: body.width - 2 * shape.border, height: body.height - shape.top)
                let strip = CGRect(x: inside.minX, y: inside.maxY - m.infoBarHeight, width: inside.width, height: m.infoBarHeight)
                let bar = m.scrollerWidth, grips = [strip.minX, strip.maxX - strip.height].map { CGRect(x: $0, y: strip.minY, width: strip.height, height: strip.height) }
                let corner = CGRect(x: inside.maxX - bar, y: inside.minY, width: bar, height: bar)
                return ([inside, strip, corner] + grips).flatMap(WindowGeometry.outline)
                    + [CGRect(x: corner.minX, y: inside.minY, width: 1, height: strip.minY - inside.minY), CGRect(x: inside.minX, y: corner.maxY - 1, width: inside.width, height: 1)]
            })
        }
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
        // A pop-up window only closes down to its tab.
        if popUp != nil { return isShaded ? NSSound.beep() : setShaded(true) }
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func performMiniaturize(_ sender: Any?) { if popUp == nil { miniaturize(sender) } else { NSSound.beep() } }

    override func performZoom(_ sender: Any?) { zoom(sender) }

    override func zoom(_ sender: Any?) {
        guard popUp == nil else { return NSSound.beep() }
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
        case #selector(performClose(_:)): return popUp == nil || !isShaded
        case #selector(performMiniaturize(_:)), #selector(performZoom(_:)): return popUp == nil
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
    private var observers: [any NSObjectProtocol] = []

    /// A pop-up window's tab, without its shadow.
    fileprivate(set) var tab: CGRect = .zero { didSet { if tab != oldValue { needsDisplay = true } } }
    private var isPopUp: Bool { (window as? ClassicWindow)?.popUp != nil }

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
        observers = [
            NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appearanceChanged() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] notification in
                let active = (notification.object as? NSWindow).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let window = self?.window as? ClassicWindow, active != ObjectIdentifier(window) else { return }
                    window.anotherBecameActive()
                }
            },
            NotificationCenter.default.addObserver(forName: NSMenu.willSendActionNotification, object: nil, queue: nil) { [weak self] notification in
                // This has to be done before the command is.
                nonisolated(unsafe) let used = notification.object as? NSMenu
                MainActor.assumeIsolated {
                    var menu = used
                    while let next = menu?.supermenu, menu !== NSApp.windowsMenu { menu = next }
                    if let menu, menu === NSApp.windowsMenu { (self?.window as? ClassicWindow)?.windowMenuUsed() }
                }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { (self?.window as? ClassicWindow)?.standAtBottom() }
            },
        ]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// It became a pop-up window or an ordinary one.
    fileprivate func formChanged() {
        if isPopUp { registerForDraggedTypes(DropHandler.types) } else { unregisterDraggedTypes() }
        needsLayout = true
        activityChanged()
        window?.invalidateCursorRects(for: self)
    }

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

    nonisolated override var isFlipped: Bool { true }

    /// The window without its shadow.
    private var frameRect: CGRect {
        let shadow = look.skin.metrics.shadow
        return CGRect(x: 0, y: 0, width: max(0, bounds.width - shadow), height: max(0, bounds.height - shadow))
    }
    private var titleBar: CGRect { CGRect(x: 0, y: 0, width: frameRect.width, height: look.skin.metrics.titleBarHeight) }

    var contentArea: CGRect {
        let m = look.skin.metrics
        if isPopUp {
            // The shadow is only along the right.
            return CGRect(x: m.popUp.border, y: m.popUp.top, width: max(0, frameRect.width - 2 * m.popUp.border), height: max(0, bounds.height - m.popUp.top - m.popUp.bottom))
        }
        return CGRect(x: m.border, y: m.titleBarHeight, width: max(0, frameRect.width - 2 * m.border),
                      height: max(0, frameRect.height - m.titleBarHeight - m.border))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        activityChanged()
    }

    func activityChanged() {
        needsDisplay = true
        boxes.forEach { $1.isHidden = !isInActiveWindow || isPopUp || !look.skin.boxes.contains($0) }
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
        let corner = look.skin.metrics.scrollerWidth, reach = isPopUp ? 0 : look.skin.metrics.growReach
        growBox.frame = CGRect(x: contentArea.maxX - corner, y: contentArea.maxY - corner, width: corner + reach, height: corner + reach)
    }

    /// What is beside a tab is not part of the window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let place = superview.map { convert(point, from: $0) } ?? point
        if isPopUp, place.y < look.skin.metrics.popUp.tabHeight, !tab.contains(place) { return nil }
        // The strip draws the grips, but this handles them.
        if grip(at: place) != nil { return self }
        return super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPopUp, let window = window as? ClassicWindow {
            // A tab on its own always looks active.
            let active = isShaded || isInActiveWindow
            let body = isShaded ? nil : CGRect(x: 0, y: tab.maxY, width: frameRect.width, height: bounds.height - tab.maxY)
            look.skin.drawPopUp(tab: tab, body: body, active: active)
            return look.skin.drawPopUpTitle(window.title, icon: window.titleIcon, in: tab, font: look.font(.system), active: active, isTarget: window.isDropTarget)
        }
        look.skin.drawFrame(frameRect, active: isInActiveWindow)
        guard let ridges, let window = window as? ClassicWindow else { return }
        look.skin.drawTitle(window.title, icon: window.titleIcon, in: titleBar, ridges: ridges, font: look.font(.system), active: isInActiveWindow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Drops on a tab

    /// The folder's drop handler, while a drag is over the tab.
    private var tabDrop: DropHandler?

    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(info) }
    /// This hears of drags anywhere in the window that its contents do not take.
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard isPopUp, tab.contains(convert(info.draggingLocation, from: nil)), let drop = (window as? ClassicWindow)?.drop else {
            draggingExited(info)
            return []
        }
        if tabDrop == nil {
            tabDrop = drop
            drop.onEnter?()
        }
        return drop.updatedOverTab(info)
    }
    override func draggingExited(_ info: (any NSDraggingInfo)?) {
        tabDrop?.exited()
        tabDrop = nil
    }
    override func draggingEnded(_ info: any NSDraggingInfo) { draggingExited(info) }
    override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool {
        defer { tabDrop = nil }
        return tabDrop?.perform(info, over: nil) ?? false
    }
    override func concludeDragOperation(_ info: (any NSDraggingInfo)?) {}

    // MARK: Resizing

    /// Which edges a drag from here would move. The title bar has none.
    func edges(at point: CGPoint) -> WindowGeometry.Edges {
        let m = look.skin.metrics, corner: CGFloat = 16
        guard !isShaded, !isPopUp, bounds.contains(point), point.y >= m.titleBarHeight, !contentArea.contains(point) else { return [] }
        var edges: WindowGeometry.Edges = []
        let low = point.y >= bounds.maxY - corner
        if point.x < (low ? corner : m.border) { edges.insert(.left) }
        if point.x >= bounds.maxX - (low ? corner : m.border + m.shadow) { edges.insert(.right) }
        if point.y >= contentArea.maxY || low && !edges.isEmpty { edges.insert(.bottom) }
        return edges
    }

    private var grips: (left: CGRect, right: CGRect)? {
        guard isPopUp, !isShaded else { return nil }
        let size: CGFloat = 14, area = contentArea, left = CGRect(x: area.minX, y: area.minY, width: size, height: size)
        return (left, left.offsetBy(dx: area.width - size, dy: 0))
    }

    /// The grip of a pop-up window that is here, if there is one.
    func grip(at point: CGPoint) -> ClassicWindow.Grip? {
        guard let grips else { return nil }
        return grips.left.contains(point) ? .left : grips.right.contains(point) ? .right : nil
    }

    override func resetCursorRects() {
        if let grips {
            addCursorRect(grips.left, cursor: .frameResize(position: .topLeft, directions: .all))
            addCursorRect(grips.right, cursor: .frameResize(position: .topRight, directions: .all))
        }
        guard !isShaded, !isPopUp else { return }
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
        guard let window = window as? ClassicWindow else { return }
        if let grip = grip(at: point) { return window.dragGrip(grip, event) }
        if isPopUp { return pressTab(event, at: point, in: window) }
        guard titleBar.contains(point) else { return }
        if event.modifierFlags.contains(.command) {
            showTitleMenu(at: point)
        } else if event.clickCount == 2 {
            if window.collapsesOnDoubleClick() { window.toggleShade(nil) }
        } else {
            window.followTitleDrag(from: window.convertPoint(toScreen: event.locationInWindow))
            window.performDrag(with: event)
        }
    }

    /// Opens or closes a pop-up window, or drags its tab.
    private func pressTab(_ event: NSEvent, at point: CGPoint, in window: ClassicWindow) {
        guard tab.contains(point) else { return }
        if event.modifierFlags.contains(.command) {
            guard let menu = window.titleMenu?() else { return }
            menu.popUp(positioning: menu.items.first, at: CGPoint(x: tab.minX, y: 0), in: self)
            return
        }
        // The second click of a double-click would undo the first.
        guard event.clickCount < 2 else { return }
        window.pressTab(event) { tab.contains(convert($0.locationInWindow, from: nil)) }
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
        let (label, subrole): (String, NSAccessibility.Subrole) = switch kind {
        case .close: ("Close", .closeButton)
        case .zoom: ("Zoom", .zoomButton)
        // The nearest there is. Nothing in accessibility means collapsing.
        case .collapse: ("Collapse", .minimizeButton)
        }
        setAccessibilityLabel(label)
        // Xounds chooses its sounds by this.
        setAccessibilitySubrole(subrole)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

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
    nonisolated override var isFlipped: Bool { true }

    private var isPopUp: Bool { (window as? ClassicWindow)?.popUp != nil }

    override func draw(_ dirtyRect: NSRect) {
        if isPopUp { look.skin.drawPopUpCorner(in: bounds, active: isInActiveWindow) } else { look.skin.drawGrowBox(in: bounds, active: isInActiveWindow) }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isPopUp else { return }
        (window as? ClassicWindow)?.dragEdges([.right, .bottom])
    }
}
