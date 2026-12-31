import AppKit
import FinderpCore

/// The outlines that fly between an icon and its window.
@MainActor
enum ZoomRects {
    /// Opens from the icon to the window, or closes the other way. Calls `done`
    /// when finished, straight away if motion is turned off.
    static func run(icon: CGRect?, window end: CGRect, closing: Bool = false, then done: @escaping () -> Void) {
        guard let icon, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return done() }
        let steps = WindowGeometry.zoomSteps(from: icon, to: end), rects = closing ? steps.reversed() : steps
        let window = OutlineWindow()
        var shown: [CGRect] = []
        Task {
            for rect in rects {
                shown += WindowGeometry.outline(rect)
                window.show(shown)
                try? await Task.sleep(for: .milliseconds(18))
            }
            window.orderOut(nil)
            done()
        }
    }
}

/// Shows lines over everything else, such as the shape of a window being dragged.
final class OutlineWindow: NSWindow {
    private let view = OutlineView()

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle]
        contentView = view
    }

    /// `lines` are rectangles to fill, on the screen.
    func show(_ lines: [CGRect]) {
        let area = lines.reduce(CGRect.null) { $0.union($1) }.integral
        guard !area.isEmpty else { return orderOut(nil) }
        view.lines = lines.map { $0.offsetBy(dx: -area.minX, dy: -area.minY) }
        setFrame(area, display: false)
        view.display()
        if !isVisible { orderFrontRegardless() }
    }

    private final class OutlineView: NSView {
        var lines: [CGRect] = []
        override func draw(_ dirtyRect: NSRect) {
            NSColor(deviceWhite: 0.53, alpha: 1).setFill()
            lines.forEach { $0.fill() }
        }
    }
}
