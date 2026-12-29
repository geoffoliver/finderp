import CoreGraphics

/// Where icons go in an icon view, top left first.
public struct IconGrid: Sendable, Equatable {
    public enum Direction: Sendable { case up, down, left, right }

    public let cell: CGSize
    public let inset: CGFloat
    public let width: CGFloat
    public let count: Int

    public init(cell: CGSize, inset: CGFloat, width: CGFloat, count: Int) {
        self.cell = cell
        self.inset = inset
        self.width = width
        self.count = count
    }

    public var columns: Int { max(1, Int((width - 2 * inset) / cell.width)) }
    private var rows: Int { (count + columns - 1) / columns }

    public var contentSize: CGSize {
        CGSize(width: max(width, cell.width + 2 * inset), height: CGFloat(rows) * cell.height + 2 * inset)
    }

    public func frame(at index: Int) -> CGRect {
        CGRect(x: inset + CGFloat(index % columns) * cell.width, y: inset + CGFloat(index / columns) * cell.height,
               width: cell.width, height: cell.height)
    }

    /// Every cell in the rows that touch `rect`.
    public func indices(in rect: CGRect) -> Range<Int> {
        guard count > 0, !rect.isNull else { return 0..<0 }
        let last = CGFloat(rows - 1)
        let first = Int(max(0, min(last, ((rect.minY - inset) / cell.height).rounded(.down))))
        let final = Int(max(0, min(last, ((rect.maxY - inset) / cell.height).rounded(.down))))
        return first * columns..<min(count, (final + 1) * columns)
    }

    public func move(from index: Int?, _ direction: Direction) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return 0 }
        return switch direction {
        case .left: max(0, index - 1)
        case .right: min(count - 1, index + 1)
        case .up: index >= columns ? index - columns : index
        // From above a short last row, down goes to the last icon.
        case .down: index / columns < rows - 1 ? min(count - 1, index + columns) : index
        }
    }
}
