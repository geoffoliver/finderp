import CoreGraphics
import Testing
@testable import FinderpCore

@Suite struct IconGridTests {
    let grid = IconGrid(cell: CGSize(width: 100, height: 70), inset: 10, width: 330, count: 8)

    @Test func cellsFillRowsFromTheLeft() {
        #expect(grid.columns == 3)
        #expect(grid.frame(at: 0) == CGRect(x: 10, y: 10, width: 100, height: 70))
        #expect(grid.frame(at: 4) == CGRect(x: 110, y: 80, width: 100, height: 70))
        #expect(grid.contentSize == CGSize(width: 330, height: 230))
    }
    @Test func narrowWindowsStillHaveOneColumn() {
        #expect(IconGrid(cell: CGSize(width: 100, height: 70), inset: 10, width: 20, count: 2).columns == 1)
    }
    @Test func onlyCellsInViewAreFound() {
        #expect(Array(grid.indices(in: CGRect(x: 0, y: 85, width: 330, height: 10))) == [3, 4, 5])
        #expect(Array(grid.indices(in: CGRect(x: 0, y: 0, width: 330, height: 5000))) == Array(0..<8))
        #expect(IconGrid(cell: CGSize(width: 100, height: 70), inset: 10, width: 330, count: 0).indices(in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }
    @Test func arrowsMoveAndStopAtTheEdges() {
        #expect(grid.move(from: 4, .left) == 3)
        #expect(grid.move(from: 4, .right) == 5)
        #expect(grid.move(from: 4, .up) == 1)
        #expect(grid.move(from: 4, .down) == 7)
        #expect(grid.move(from: 0, .left) == 0)
        #expect(grid.move(from: 1, .up) == 1)
        #expect(grid.move(from: 7, .right) == 7)
        #expect(grid.move(from: 5, .down) == 7)
        #expect(grid.move(from: 6, .down) == 6)
        #expect(grid.move(from: nil, .down) == 0)
    }
}
