import Foundation
import Testing
@testable import FinderpCore

@Suite struct DropRuleTests {
    let disks = MountedDisks(points: ["/", "/Volumes/USB", "/Volumes/USB 2", "/System/Volumes/Data"])
    func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
    func action(_ sources: [String], into folder: String, canCopy: Bool = true, canMove: Bool = true) -> DropRule.Action? {
        DropRule.action(for: sources.map(url), into: url(folder), canCopy: canCopy, canMove: canMove, disks: disks)
    }

    @Test func movesWithinADiskAndCopiesBetweenDisks() {
        #expect(action(["/Users/g/a"], into: "/Users/g/Docs") == .move)
        #expect(action(["/Users/g/a"], into: "/Volumes/USB/Docs") == .copy)
        #expect(action(["/Volumes/USB/a"], into: "/Volumes/USB 2") == .copy)
        #expect(action(["/Volumes/USB/a"], into: "/Volumes/USB/b") == .move)
        // One from elsewhere is enough: nothing should leave its disk unasked.
        #expect(action(["/Users/g/a", "/Volumes/USB/a"], into: "/Users/g/Docs") == .copy)
        #expect(action(["/System/Volumes/Data/Users/g/a"], into: "/Users/g/Docs") == .move)
    }

    @Test func whatIsAllowedDecidesFirst() {
        #expect(action(["/Users/g/a"], into: "/Users/g/Docs", canMove: false) == .copy)
        #expect(action(["/Users/g/a"], into: "/Volumes/USB", canCopy: false) == .move)
        #expect(action(["/Users/g/a"], into: "/Users/g/Docs", canCopy: false, canMove: false) == nil)
        #expect(action([], into: "/Users/g/Docs") == nil)
    }

    @Test func nothingGoesInsideItself() {
        #expect(action(["/Users/g/A"], into: "/Users/g/A") == nil)
        #expect(action(["/Users/g/A"], into: "/Users/g/A/B") == nil)
        #expect(action(["/Users/g/x", "/Users/g/A"], into: "/Users/g/A", canMove: false) == nil)
        #expect(action(["/Users/g/A"], into: "/Users/g/AB") == .move)
        #expect(action(["/"], into: "/Users/g/A") == nil)
    }

    @Test func itemsAlreadyThereAreOnlyCopiedOnRequest() {
        #expect(action(["/Users/g/a", "/Users/g/b"], into: "/Users/g") == nil)
        #expect(action(["/Users/g/a"], into: "/Users/g", canCopy: false) == nil)
        #expect(action(["/Users/g/a"], into: "/Users/g", canMove: false) == .copy)
        #expect(action(["/Users/g/a", "/Users/g/Docs/b"], into: "/Users/g") == .move)
    }

    @Test func theComputerHoldsOnlyDisks() { #expect(action(["/Users/g/a"], into: "/Volumes") == nil) }

    @Test func mountedDisksAreReadFromTheSystem() { #expect(MountedDisks.current().disk(holding: "/Users") == "/") }
}
