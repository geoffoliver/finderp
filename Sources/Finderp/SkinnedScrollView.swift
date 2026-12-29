import AppKit
import FinderpSkin

/// A scroll view that always shows classic scroll bars.
final class SkinnedScrollView: NSScrollView {
    init(document: NSView, look: SkinAppearance) {
        super.init(frame: .zero)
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

final class SkinnedScroller: NSScroller {
    private enum Part { case back, forward }

    private let look: SkinAppearance
    private let isVertical: Bool
    private var pressed: Part?

    init(vertical: Bool, look: SkinAppearance) {
        self.look = look
        isVertical = vertical
        // NSScroller takes its direction from its first frame.
        super.init(frame: vertical ? CGRect(x: 0, y: 0, width: 16, height: 100) : CGRect(x: 0, y: 0, width: 100, height: 16))
        scrollerStyle = .legacy
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override class var isCompatibleWithOverlayScrollers: Bool { false }
    // AppKit asks the class, so this cannot vary by skin. Every skin so far uses 16.
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 16 }
    override var isFlipped: Bool { true }

    // MARK: Geometry

    private var length: CGFloat { isVertical ? bounds.height : bounds.width }
    private var breadth: CGFloat { isVertical ? bounds.width : bounds.height }
    private var arrow: CGFloat { min(breadth, floor(length / 2)) }
    private var trackLength: CGFloat { max(0, length - 2 * arrow) }
    private var canScroll: Bool { isEnabled && knobProportion > 0 && knobProportion < 0.9999 }
    private var knobLength: CGFloat { max(min(16, trackLength), (trackLength * knobProportion).rounded()) }

    private func rect(from start: CGFloat, length: CGFloat) -> CGRect {
        isVertical ? CGRect(x: 0, y: start, width: breadth, height: length) : CGRect(x: start, y: 0, width: length, height: breadth)
    }

    private var knobRect: CGRect? {
        guard canScroll, trackLength > 20 else { return nil }
        return rect(from: arrow + ((trackLength - knobLength) * CGFloat(doubleValue)).rounded(), length: knobLength)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawScroller(track: rect(from: arrow, length: trackLength), knob: knobRect, vertical: isVertical)
        look.skin.drawScrollArrow(isVertical ? .up : .left, in: rect(from: 0, length: arrow), pressed: pressed == .back, enabled: canScroll)
        look.skin.drawScrollArrow(isVertical ? .down : .right, in: rect(from: length - arrow, length: arrow), pressed: pressed == .forward, enabled: canScroll)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard canScroll, let view = enclosingScrollView else { return }
        let at = position(event)
        if at < arrow {
            repeatWhilePressed(.back) { self.scroll(view, by: -self.line(view)) }
        } else if at >= length - arrow {
            repeatWhilePressed(.forward) { self.scroll(view, by: self.line(view)) }
        } else if let knob = knobRect {
            let start = isVertical ? knob.minY : knob.minX
            if at >= start, at < start + knobLength {
                dragKnob(view, grabbedAt: at - start)
            } else {
                page(view, forward: at > start)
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
            let fraction = max(0, min(1, (position(next) - offset - arrow) / room))
            scroll(view, to: fraction * range(view))
        }
    }

    private func page(_ view: NSScrollView, forward: Bool) {
        let visible = isVertical ? view.contentView.bounds.height : view.contentView.bounds.width
        let step = max(16, visible - line(view))
        repeatWhilePressed(nil) {
            // Stops when the knob reaches the pointer.
            guard let window = self.window, let knob = self.knobRect else { return }
            let p = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let at = self.isVertical ? p.y : p.x
            let start = self.isVertical ? knob.minY : knob.minX
            if forward ? at > start + self.knobLength : at < start { self.scroll(view, by: forward ? step : -step) }
        }
    }

    private func repeatWhilePressed(_ part: Part?, _ action: () -> Void) {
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
