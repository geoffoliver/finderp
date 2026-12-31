import CoreGraphics
import Foundation
import Testing
@testable import FinderpCore

@Suite struct IconPlacesTests {
    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    func places(_ arrangement: IconArrangement, _ known: [String: CGPoint] = [:]) -> IconPlaces { IconPlaces(arrangement: arrangement, places: known) }

    @Test func withNothingKnownItLooksTheSameAsKeptArranged() {
        var p = places(.free)
        #expect(p.settle(["a", "b", "c", "d", "e"], columns: 3) == [at(0, 0), at(1, 0), at(2, 0), at(0, 1), at(1, 1)])
    }
    @Test func newIconsTakeTheFirstFreeSpace() {
        var p = places(.free, ["a": at(0, 0), "b": at(1.4, 0.5)])
        // "b" touches four spaces.
        #expect(p.settle(["a", "b", "new", "newer"], columns: 3) == [at(0, 0), at(1.4, 0.5), at(0, 1), at(0, 2)])
        // They stay there when the window changes width.
        #expect(p.settle(["a", "b", "new", "newer"], columns: 9)[2] == at(0, 1))
    }
    @Test func cleaningUpMovesEachIconToTheNearestSpaceOfItsOwn() {
        var p = places(.free, ["a": at(0.3, 0.2), "b": at(0.4, 0.3), "far": at(7.6, 4.4)])
        _ = p.settle(["a", "b", "far"], columns: 3)
        p.cleanUp(["a", "b", "far"])
        #expect(p.places["a"] == at(0, 0) && p.places["far"] == at(8, 4))
        #expect(p.places["b"] == at(1, 0))
        let once = p
        p.cleanUp(["a", "b", "far"])
        #expect(p == once)
    }
    @Test func theGridNeverHoldsTwoIconsInOneSpace() {
        var p = places(.grid, ["a": at(1, 1), "b": at(1, 1), "c": at(1.2, 0.9)])
        let settled = p.settle(["a", "b", "c", "d"], columns: 3)
        #expect(Set(settled.map { "\($0)" }).count == 4)
        #expect(settled.allSatisfy { $0.x == $0.x.rounded() && $0.y == $0.y.rounded() })
    }
    @Test func draggedIconsKeepTheirShapeAndStayInside() {
        let names = ["a", "b", "c"]
        var p = places(.free, ["a": at(1, 1), "b": at(2, 1.5), "c": at(5, 5)])
        p.move(["a", "b"], by: CGVector(dx: 0.25, dy: 2), among: names)
        #expect(p.places == ["a": at(1.25, 3), "b": at(2.25, 3.5), "c": at(5, 5)])
        p.move(["a", "b"], by: CGVector(dx: -9, dy: 0), among: names)
        #expect(p.places["a"] == at(0, 3) && p.places["b"] == at(1, 3.5))
    }
    @Test func onTheGridADraggedIconGivesWayToOneAlreadyThere() {
        var p = places(.grid, ["a": at(0, 0), "b": at(1, 0)])
        p.move(["a"], by: CGVector(dx: 1.1, dy: 0.2), among: ["a", "b"])
        #expect(p.places["b"] == at(1, 0) && p.places["a"] != at(1, 0))
        // A small nudge goes back where it was.
        p = places(.grid, ["a": at(0, 0), "b": at(1, 0)])
        p.move(["a"], by: CGVector(dx: 0.3, dy: 0.2), among: ["a", "b"])
        #expect(p.places["a"] == at(0, 0))
    }
    @Test func thingsDroppedLandWhereTheyWereDropped() {
        var p = places(.free, ["a": at(0, 0)])
        p.put(["x", "y"], at: at(3.2, 2.1), among: ["a"])
        #expect(p.places["x"] == at(3.2, 2.1))
        #expect(p.places["y"] != nil && p.places["y"] != p.places["x"])
        p.arrangement = .grid
        p.put(["z"], at: at(0.1, 0), among: ["a", "x", "y"])
        #expect(p.places["z"] == at(1, 0) || p.places["z"] == at(0, 1))
    }
    @Test func arrangingOnceFillsRowsInOrder() {
        var p = places(.free, ["a": at(4, 4)])
        p.arrange(["b", "a", "c"], columns: 2)
        #expect(p.places == ["b": at(0, 0), "a": at(1, 0), "c": at(0, 1)])
    }
    @Test func aRenamedItemKeepsItsPlace() {
        var p = places(.free, ["a": at(4, 4)])
        p.rename("a", to: "b")
        // The old name may still be showing.
        #expect(p.places == ["a": at(4, 4), "b": at(4, 4)])
        p.forget("a")
        #expect(p.places == ["b": at(4, 4)])
        p.rename("missing", to: "c")
        #expect(p.places.count == 1)
    }
    @Test func manyIconsOnOneSpotAreStillQuick() {
        let names = (0..<3000).map(String.init)
        var p = places(.grid, Dictionary(uniqueKeysWithValues: names.map { ($0, at(0, 0)) }))
        let start = ContinuousClock.now
        #expect(Set(p.settle(names, columns: 5).map { "\($0)" }).count == 3000)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    // MARK: The grid that shows them

    var loose: IconGrid {
        IconGrid(cell: CGSize(width: 100, height: 50), inset: 0, width: 330, places: [at(0, 0), at(1.5, 0.2), at(5, 0), at(0, 3), at(1, 3)])
    }
    @Test func placedIconsCanMakeTheContentsWider() {
        #expect(loose.frame(at: 1) == CGRect(x: 150, y: 10, width: 100, height: 50))
        #expect(loose.contentSize == CGSize(width: 600, height: 200))
        #expect(Array(loose.indices(in: CGRect(x: 0, y: 0, width: 260, height: 40))) == [0, 1])
    }
    @Test func arrowsGoToTheNearestIconThatWay() {
        #expect(loose.move(from: 0, .right) == 1)
        #expect(loose.move(from: 1, .right) == 2)
        #expect(loose.move(from: 2, .right) == 2)
        #expect(loose.move(from: 2, .left) == 1)
        #expect(loose.move(from: 0, .down) == 3)
        #expect(loose.move(from: 4, .up) == 1)
        #expect(loose.move(from: nil, .down) == 0)
    }
}
