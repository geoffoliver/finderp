import CoreGraphics
import Foundation

/// Window arithmetic. Screen coordinates, with the origin at the bottom left.
public enum WindowGeometry {
    public static func shaded(_ frame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    public static func unshaded(_ frame: CGRect, height: CGFloat) -> CGRect {
        shaded(frame, height: height)
    }

    public struct Edges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), bottom = Edges(rawValue: 4)
    }

    /// `dx` and `dy` are how far the pointer moved. Only `edges` move with it.
    public static func resized(_ start: CGRect, dx: CGFloat, dy: CGFloat, edges: Edges = [.right, .bottom], minimum: CGSize) -> CGRect {
        let wider = edges.contains(.left) ? -dx : edges.contains(.right) ? dx : 0
        let width = max(minimum.width, start.width + wider)
        let height = edges.contains(.bottom) ? max(minimum.height, start.height - dy) : start.height
        return CGRect(x: edges.contains(.left) ? start.maxX - width : start.minX, y: start.maxY - height, width: width, height: height)
    }

    /// Moves a frame only if its title bar could not otherwise be grabbed.
    public static func reachable(_ frame: CGRect, titleHeight: CGFloat, screens: [CGRect]) -> CGRect {
        guard let first = screens.first else { return frame }
        let title = shaded(frame, height: titleHeight)
        for screen in screens {
            let visible = title.intersection(screen)
            if visible.width >= min(60, title.width), visible.height >= titleHeight { return frame }
        }
        func overlap(_ s: CGRect) -> CGFloat { let i = frame.intersection(s); return i.isNull ? 0 : i.width * i.height }
        let best = screens.max { overlap($0) < overlap($1) }.flatMap { overlap($0) > 0 ? $0 : nil } ?? first
        var fixed = frame
        fixed.origin.x = max(best.minX, min(frame.minX, best.maxX - frame.width))
        let top = min(best.maxY, max(frame.maxY, best.minY + min(frame.height, best.height)))
        fixed.origin.y = top - frame.height
        return fixed
    }

    /// Where a pop-up window goes. When open, its tab is `tabOffset` from its left edge.
    public struct PopUp: Equatable, Sendable {
        public var frame: CGRect
        public var tabOffset: CGFloat
        public var tabX: CGFloat

        public init(frame: CGRect, tabOffset: CGFloat, tabX: CGFloat) {
            self.frame = frame
            self.tabOffset = tabOffset
            self.tabX = tabX
        }
    }

    /// Stands a pop-up window on the bottom of the screen. The tab stays where it
    /// is, and `window` slides along behind it to stay on the screen. `inset` is
    /// how far the tab is from the window's left edge when there is room.
    public static func popUp(tabX: CGFloat, tab: CGSize, inset: CGFloat, window: CGSize, isOpen: Bool, screen: CGRect) -> PopUp {
        let x = max(screen.minX + inset, min(tabX, screen.maxX - inset - tab.width))
        guard isOpen else { return PopUp(frame: CGRect(x: x, y: screen.minY, width: tab.width, height: tab.height), tabOffset: 0, tabX: x) }
        // The menu bar, and a little more, stays in reach.
        let width = min(window.width, screen.width), height = min(window.height, screen.height - 40)
        let left = max(screen.minX, min(x - inset, screen.maxX - width))
        return PopUp(frame: CGRect(x: left, y: screen.minY, width: width, height: height), tabOffset: x - left, tabX: x)
    }

    /// The first place from the left with room for another tab.
    public static func freeTabX(width: CGFloat, taken: [ClosedRange<CGFloat>], screen: CGRect, inset: CGFloat) -> CGFloat {
        let gap: CGFloat = 4
        var x = screen.minX + inset
        for tab in taken.sorted(by: { $0.lowerBound < $1.lowerBound }) where tab.upperBound >= x {
            if x + width + gap <= tab.lowerBound { break }
            x = tab.upperBound + gap
        }
        return x + width <= screen.maxX ? x : screen.minX + inset
    }

    /// Fits the window to its contents, moving it only as far as needed.
    public static func zoomed(_ frame: CGRect, ideal: CGSize, minimum: CGSize, screen: CGRect) -> CGRect {
        let width = min(screen.width, max(minimum.width, ideal.width))
        let height = min(screen.height, max(minimum.height, ideal.height))
        let x = max(screen.minX, min(frame.minX, screen.maxX - width))
        let y = max(screen.minY, min(frame.maxY, screen.maxY) - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The outlines Mac OS 9 draws as an icon opens into a window. Each is 1.4
    /// times as far along as the one before, stopping short of the window.
    public static func zoomSteps(from start: CGRect, to end: CGRect, count: Int = 6) -> [CGRect] {
        (0..<count).map { step in
            let t = pow(1.4, CGFloat(step - count))
            func along(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * t).rounded() }
            return CGRect(x: along(start.minX, end.minX), y: along(start.minY, end.minY),
                          width: along(start.width, end.width), height: along(start.height, end.height))
        }
    }
}
