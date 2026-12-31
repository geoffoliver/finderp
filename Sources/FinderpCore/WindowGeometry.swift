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
    /// is, and `window` slides along behind it to stay on the screen. `offset` is
    /// how far the tab is from the window's left edge when there is room, and
    /// `inset` the least it can be from either edge.
    public static func popUp(tabX: CGFloat, tab: CGSize, inset: CGFloat, offset: CGFloat? = nil, window: CGSize, isOpen: Bool, screen: CGRect) -> PopUp {
        let x = max(screen.minX + inset, min(tabX, screen.maxX - inset - tab.width))
        guard isOpen else { return PopUp(frame: CGRect(x: x, y: screen.minY, width: tab.width, height: tab.height), tabOffset: 0, tabX: x) }
        // The menu bar, and a little more, stays in reach.
        let width = min(window.width, screen.width), height = min(window.height, screen.height - 40)
        let along = max(inset, min(offset ?? inset, width - inset - tab.width))
        let left = max(screen.minX, min(x - along, screen.maxX - width))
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

    /// Where a tab dropped at `x` goes: there, or in the nearest place with room for it.
    public static func nearestTabX(_ x: CGFloat, width: CGFloat, taken: [ClosedRange<CGFloat>], screen: CGRect, inset: CGFloat) -> CGFloat {
        let gap: CGFloat = 4, first = screen.minX + inset, last = max(first, screen.maxX - inset - width)
        let wanted = max(first, min(x, last))
        let places = [wanted] + taken.flatMap { [$0.lowerBound - gap - width, $0.upperBound + gap] }
        return places.filter { place in
            (first...last).contains(place) && taken.allSatisfy { place + width <= $0.lowerBound || place >= $0.upperBound }
        }.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
    }

    /// Resizes a pop-up window by one of the grips in its top corners. The bottom
    /// and the other side stay, and so does the tab unless an edge reaches it.
    public static func gripped(_ start: CGRect, tabOffset: CGFloat, tabWidth: CGFloat, inset: CGFloat, dx: CGFloat, dy: CGFloat, left: Bool,
                               minimum: CGSize, screen: CGRect) -> PopUp {
        let tabX = start.minX + tabOffset, height = min(max(minimum.height, start.height + dy), screen.height - 40)
        let least = max(minimum.width, tabWidth + inset + (left ? inset : tabOffset))
        let width = left ? min(max(least, start.width - dx), start.maxX - screen.minX) : min(max(least, start.width + dx), screen.maxX - start.minX)
        let x = left ? start.maxX - width : start.minX, newTab = max(tabX, x + inset)
        return PopUp(frame: CGRect(x: x, y: start.minY, width: width, height: height), tabOffset: newTab - x, tabX: newTab)
    }

    /// The four sides of a rectangle, one point thick.
    public static func outline(_ r: CGRect) -> [CGRect] {
        [CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), CGRect(x: r.minX, y: r.minY, width: r.width, height: 1),
         CGRect(x: r.minX, y: r.minY, width: 1, height: r.height), CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height)]
    }

    /// The lines around a pop-up window and its tab, one point thick.
    public static func popUpOutline(_ frame: CGRect, tabOffset: CGFloat, tab: CGSize) -> [CGRect] {
        let left = frame.minX + tabOffset, right = left + tab.width, body = frame.maxY - tab.height
        return [
            CGRect(x: left, y: frame.maxY - 1, width: tab.width, height: 1),
            CGRect(x: left, y: body, width: 1, height: tab.height),
            CGRect(x: right - 1, y: body, width: 1, height: tab.height),
            CGRect(x: frame.minX, y: body - 1, width: tabOffset + 1, height: 1),
            CGRect(x: right - 1, y: body - 1, width: frame.maxX - right + 1, height: 1),
            CGRect(x: frame.minX, y: frame.minY, width: 1, height: body - frame.minY),
            CGRect(x: frame.maxX - 1, y: frame.minY, width: 1, height: body - frame.minY),
            CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 1),
        ]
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

/// Follows a window dragged by its title bar or tab, near the bottom of the
/// screen or away from it.
public struct PopUpDrag: Sendable {
    public enum Shape: Equatable, Sendable {
        /// Only the tab shows.
        case closed(tabX: CGFloat)
        /// A pop-up window with `height` of it above the bottom of the screen.
        case raised(tabX: CGFloat, height: CGFloat)
        case window(left: CGFloat, top: CGFloat)
    }

    private let left: CGFloat, top: CGFloat, pointer: CGPoint
    private let tabOffset: CGFloat, tabHeight: CGFloat, height: CGFloat
    private var screen: CGRect
    private var isWindow: Bool
    /// Where the tab was when last at the bottom.
    private var tabX: CGFloat

    /// `height` is that of the whole window, and `pointer` where the drag starts.
    public init(left: CGFloat, top: CGFloat, pointer: CGPoint, tabOffset: CGFloat, tabHeight: CGFloat, height: CGFloat, screen: CGRect, isWindow: Bool) {
        self.left = left
        self.top = top
        self.pointer = pointer
        self.tabOffset = tabOffset
        self.tabHeight = tabHeight
        self.height = height
        self.screen = screen
        self.isWindow = isWindow
        tabX = left + tabOffset
    }

    /// What letting go here would leave. `screen` is the one the pointer is on.
    public mutating func move(to now: CGPoint, screen: CGRect) -> Shape {
        let slack: CGFloat = 5, x = left + now.x - pointer.x, y = top + now.y - pointer.y, shown = y - screen.minY
        let isClosed = shown <= tabHeight + slack
        if isClosed || screen != self.screen { tabX = x + tabOffset }
        self.screen = screen
        if isClosed { return .closed(tabX: tabX) }
        if !isWindow, shown <= height + slack { return .raised(tabX: tabX, height: min(shown, height)) }
        isWindow = true
        return .window(left: x, top: y)
    }
}
