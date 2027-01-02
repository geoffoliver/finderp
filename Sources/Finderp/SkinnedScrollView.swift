import AppKit
import FinderpSkin

/// A scroll view that always shows classic scroll bars.
final class SkinnedScrollView: NSScrollView {
    init(document: NSView, look: SkinAppearance) {
        super.init(frame: .zero)
        // Or its background can cover the window's edge.
        clipsToBounds = true
        drawsBackground = true
        backgroundColor = look.skin.palette.content
        borderType = .noBorder
        automaticallyAdjustsContentInsets = false
        super.scrollerStyle = .legacy
        verticalScroller = SkinnedScroller(vertical: true, look: look)
        horizontalScroller = SkinnedScroller(vertical: false, look: look)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = false
        documentView = document
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// macOS changes this when a mouse is plugged in or a setting changes.
    override var scrollerStyle: NSScroller.Style {
        get { .legacy }
        set { super.scrollerStyle = .legacy }
    }

    /// NSCollectionView turns this off. Both bars always show, as in the classic
    /// Finder, which also keeps the vertical one clear of the grow box.
    override var hasHorizontalScroller: Bool {
        get { super.hasHorizontalScroller }
        set { super.hasHorizontalScroller = true }
    }
}

class SkinnedScroller: NSScroller, ActivityDependent {
    private let look: SkinAppearance
    private let isVertical: Bool
    private var pressed: ScrollerState.Arrow?

    init(vertical: Bool, look: SkinAppearance) {
        self.look = look
        isVertical = vertical
        // NSScroller takes its direction from its first frame.
        super.init(frame: vertical ? CGRect(x: 0, y: 0, width: 15, height: 100) : CGRect(x: 0, y: 0, width: 100, height: 15))
        scrollerStyle = .legacy
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override class var isCompatibleWithOverlayScrollers: Bool { false }
    // AppKit asks the class, so this cannot vary by skin. Every skin so far uses 15.
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 15 }
    nonisolated override var isFlipped: Bool { true }

    // MARK: Geometry

    private var metrics: SkinMetrics { look.skin.metrics }
    private var length: CGFloat { isVertical ? bounds.height : bounds.width }
    private let arrow = ScrollerState.arrowLength
    /// The track lies between the arrows, or before them if they sit together. A bar too short for them has no track.
    private var trackLength: CGFloat { max(0, length - 2 * arrow) }
    private var trackStart: CGFloat { metrics.arrowsAtBothEnds ? arrow : 0 }
    private var canScroll: Bool { isEnabled && knobProportion > 0 && knobProportion < 0.9999 }
    private var knobLength: CGFloat { min(trackLength, metrics.knobLength ?? max(14, (trackLength * knobProportion).rounded())) }

    private var knob: Range<CGFloat>? {
        guard canScroll, trackLength > 20 else { return nil }
        let start = trackStart + ((trackLength - knobLength) * CGFloat(doubleValue)).rounded()
        return start..<start + knobLength
    }

    private var backArrowStart: CGFloat { metrics.arrowsAtBothEnds ? 0 : length - 2 * arrow }

    /// Accessibility takes the parts' places from here, and Xounds chooses its sounds by them.
    override func rect(for part: NSScroller.Part) -> NSRect {
        func along(_ start: CGFloat, _ end: CGFloat) -> NSRect {
            guard end > start else { return .zero }
            return isVertical ? NSRect(x: 0, y: start, width: bounds.width, height: end - start) : NSRect(x: start, y: 0, width: end - start, height: bounds.height)
        }
        switch part {
        case .knob: return knob.map { along($0.lowerBound, $0.upperBound) } ?? .zero
        case .knobSlot: return along(trackStart, trackStart + trackLength)
        case .decrementPage: return knob.map { along(trackStart, $0.lowerBound) } ?? .zero
        case .incrementPage: return knob.map { along($0.upperBound, trackStart + trackLength) } ?? .zero
        case .decrementLine: return along(backArrowStart, backArrowStart + arrow)
        case .incrementLine: return along(length - arrow, length)
        default: return .zero
        }
    }

    // MARK: Drawing

    /// AppKit redraws only where its own knob would be. Ours is another shape,
    /// so a partial redraw would leave pieces of it behind.
    override func setNeedsDisplay(_ invalid: NSRect) { super.setNeedsDisplay(bounds) }
    override var doubleValue: Double { didSet { needsDisplay = true } }
    override var knobProportion: CGFloat { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawScroller(ScrollerState(knob: knob, pressed: pressed), in: bounds, vertical: isVertical, active: isInActiveWindow)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        // A scroll bar is not inside what it scrolls, so enclosingScrollView is nil.
        guard canScroll, let view = superview as? NSScrollView else { return }
        let at = position(event)
        let back = backArrowStart
        if at >= back, at < back + arrow {
            repeatWhilePressed(.back) { self.scroll(view, by: -self.line(view)) }
        } else if at >= length - arrow {
            repeatWhilePressed(.forward) { self.scroll(view, by: self.line(view)) }
        } else if let knob {
            if knob.contains(at) {
                dragKnob(view, grabbedAt: at - knob.lowerBound)
            } else {
                page(view, forward: at > knob.lowerBound)
            }
        }
    }

    private func position(_ event: NSEvent) -> CGFloat {
        let p = convert(event.locationInWindow, from: nil)
        return isVertical ? p.y : p.x
    }

    private func line(_ view: NSScrollView) -> CGFloat {
        max(16, isVertical ? view.verticalLineScroll : view.horizontalLineScroll)
    }

    private func dragKnob(_ view: NSScrollView, grabbedAt offset: CGFloat) {
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let room = trackLength - knobLength
            guard room > 0 else { continue }
            let fraction = max(0, min(1, (position(next) - trackStart - offset) / room))
            scroll(view, to: fraction * range(view))
        }
    }

    private func page(_ view: NSScrollView, forward: Bool) {
        let visible = isVertical ? view.contentView.bounds.height : view.contentView.bounds.width
        let step = max(16, visible - line(view))
        repeatWhilePressed(nil) {
            // Stops when the knob reaches the pointer.
            guard let window = self.window, let knob = self.knob else { return }
            let p = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let at = self.isVertical ? p.y : p.x
            if forward ? at > knob.upperBound : at < knob.lowerBound { self.scroll(view, by: forward ? step : -step) }
        }
    }

    private func repeatWhilePressed(_ part: ScrollerState.Arrow?, _ action: () -> Void) {
        pressed = part
        needsDisplay = true
        action()
        var wait = 0.35
        while true {
            let next = window?.nextEvent(matching: [.leftMouseUp], until: Date(timeIntervalSinceNow: wait), inMode: .eventTracking, dequeue: true)
            if next != nil || window == nil { break }
            wait = 0.05
            action()
        }
        pressed = nil
        needsDisplay = true
    }

    private func range(_ view: NSScrollView) -> CGFloat {
        let document = view.documentView?.frame.size ?? .zero, visible = view.contentView.bounds.size
        return max(0, isVertical ? document.height - visible.height + view.contentView.contentInsets.top : document.width - visible.width)
    }

    private func scroll(_ view: NSScrollView, by amount: CGFloat) {
        let origin = view.contentView.bounds.origin
        let top = isVertical ? view.contentView.contentInsets.top : 0
        scroll(view, to: (isVertical ? origin.y + top : origin.x) + amount)
    }

    /// `offset` is measured from the start of the document.
    private func scroll(_ view: NSScrollView, to offset: CGFloat) {
        let clip = view.contentView
        let value = max(0, min(range(view), offset)).rounded()
        var origin = clip.bounds.origin
        if isVertical { origin.y = value - clip.contentInsets.top } else { origin.x = value }
        clip.scroll(to: origin)
        view.reflectScrolledClipView(clip)
        window?.displayIfNeeded()
    }
}
