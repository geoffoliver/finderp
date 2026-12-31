import CoreGraphics

/// Where icons go in an icon view: in rows from the top left, or in places of their own.
public struct IconGrid: Sendable, Equatable {
    public enum Direction: Sendable { case up, down, left, right }

    public let cell: CGSize
    public let inset: CGFloat
    public let width: CGFloat
    public let count: Int
    /// In spaces of the grid, or nil for rows.
    private let places: [CGPoint]?

    public init(cell: CGSize, inset: CGFloat, width: CGFloat, count: Int) {
        self.cell = cell
        self.inset = inset
        self.width = width
        self.count = count
        places = nil
    }

    public init(cell: CGSize, inset: CGFloat, width: CGFloat, places: [CGPoint]) {
        self.cell = cell
        self.inset = inset
        self.width = width
        count = places.count
        self.places = places
    }

    public var columns: Int { max(1, Int((width - 2 * inset) / cell.width)) }
    private var rows: Int { (count + columns - 1) / columns }

    public var contentSize: CGSize {
        if let places {
            let right = places.map(\.x).max().map { $0 + 1 } ?? 0, bottom = places.map(\.y).max().map { $0 + 1 } ?? 0
            return CGSize(width: max(width, ceil(right * cell.width) + 2 * inset), height: ceil(bottom * cell.height) + 2 * inset)
        }
        return CGSize(width: max(width, cell.width + 2 * inset), height: CGFloat(rows) * cell.height + 2 * inset)
    }

    public func frame(at index: Int) -> CGRect {
        if let place = places?[index] {
            // Whole points keep icons and text sharp.
            return CGRect(x: inset + (place.x * cell.width).rounded(), y: inset + (place.y * cell.height).rounded(), width: cell.width, height: cell.height)
        }
        return CGRect(x: inset + CGFloat(index % columns) * cell.width, y: inset + CGFloat(index / columns) * cell.height,
               width: cell.width, height: cell.height)
    }

    /// The icons that touch `rect`, or for rows, every icon in the rows that do.
    public func indices(in rect: CGRect) -> [Int] {
        guard count > 0, !rect.isNull else { return [] }
        if places != nil { return (0..<count).filter { frame(at: $0).intersects(rect) } }
        let last = CGFloat(rows - 1)
        let first = Int(max(0, min(last, ((rect.minY - inset) / cell.height).rounded(.down))))
        let final = Int(max(0, min(last, ((rect.maxY - inset) / cell.height).rounded(.down))))
        return Array(first * columns..<min(count, (final + 1) * columns))
    }

    public func move(from index: Int?, _ direction: Direction) -> Int? {
        guard count > 0 else { return nil }
        if let places { return Self.move(from: index, direction, places) }
        guard let index else { return 0 }
        return switch direction {
        case .left: max(0, index - 1)
        case .right: min(count - 1, index + 1)
        case .up: index >= columns ? index - columns : index
        // From above a short last row, down goes to the last icon.
        case .down: index / columns < rows - 1 ? min(count - 1, index + columns) : index
        }
    }

    /// Goes to the nearest icon that is more that way than to either side.
    private static func move(from index: Int?, _ direction: Direction, _ places: [CGPoint]) -> Int? {
        guard let index, places.indices.contains(index) else {
            return places.indices.min { (places[$0].y, places[$0].x) < (places[$1].y, places[$1].x) }
        }
        let start = places[index]
        func cost(_ i: Int) -> CGFloat? {
            let dx = places[i].x - start.x, dy = places[i].y - start.y
            let (ahead, aside) = switch direction {
            case .left: (-dx, abs(dy))
            case .right: (dx, abs(dy))
            case .up: (-dy, abs(dx))
            case .down: (dy, abs(dx))
            }
            return ahead > 0 && ahead >= aside ? ahead + 2 * aside : nil
        }
        return places.indices.compactMap { i in cost(i).map { (i, $0) } }.min { $0.1 < $1.1 }?.0 ?? index
    }
}
