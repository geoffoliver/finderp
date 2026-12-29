import AppKit
import FinderpCore

/// The outlines that fly between an icon and its window.
@MainActor
enum ZoomRects {
    private static let outline = NSColor(deviceWhite: 0.53, alpha: 1)

    /// Opens from the icon to the window, or closes the other way. Calls `done`
    /// when finished, straight away if motion is turned off.
    static func run(icon: CGRect?, window end: CGRect, closing: Bool = false, then done: @escaping () -> Void) {
        guard let icon, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return done() }
        let steps = WindowGeometry.zoomSteps(from: icon, to: end), rects = closing ? steps.reversed() : steps
        let area = rects.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1).integral
        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle]
        let view = OutlineView(frame: CGRect(origin: .zero, size: area.size))
        window.contentView = view
        window.orderFront(nil)
        Task {
            for rect in rects {
                view.rects.append(rect.offsetBy(dx: -area.minX, dy: -area.minY))
                view.display()
                try? await Task.sleep(for: .milliseconds(18))
            }
            window.orderOut(nil)
            done()
        }
    }

    private final class OutlineView: NSView {
        var rects: [CGRect] = []
        override func draw(_ dirtyRect: NSRect) {
            outline.setFill()
            rects.forEach { $0.frame(withWidth: 1) }
        }
    }
}
