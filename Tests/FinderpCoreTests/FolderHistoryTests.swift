import Foundation
import Testing
@testable import FinderpCore

@Suite struct FolderHistoryTests {
    let a = URL(fileURLWithPath: "/x/a", isDirectory: true), b = URL(fileURLWithPath: "/x/b", isDirectory: true), c = URL(fileURLWithPath: "/x/b/c", isDirectory: true)
    private func visited(_ folders: URL...) -> FolderHistory {
        var history = FolderHistory(folders[0])
        folders.dropFirst().forEach { history.visit($0) }
        return history
    }

    @Test func backAndForwardRetraceTheWay() {
        var h = visited(a, b, c)
        #expect(h.current == c && h.back == b && h.forward == nil)
        h.goBack()
        h.goBack()
        #expect(h.current == a && h.back == nil && h.forward == b)
        h.goBack()
        #expect(h.current == a)
        h.goForward()
        #expect(h.current == b && h.back == a && h.forward == c)
    }

    @Test func goingSomewhereNewForgetsTheWayForward() {
        var h = visited(a, b)
        h.goBack()
        h.visit(c)
        #expect(h.back == a && h.forward == nil)
    }

    @Test func visitingTheSameFolderAgainIsNotAStep() {
        var h = visited(a)
        h.visit(URL(fileURLWithPath: "/x/a"))
        #expect(h.back == nil)
    }

    @Test func renamedFoldersAreFollowed() {
        var h = visited(b, c, a)
        h.relocate(b, to: URL(fileURLWithPath: "/x/new", isDirectory: true))
        #expect(h.current == a && h.back?.path == "/x/new/c")
        h.goBack()
        #expect(h.back?.path == "/x/new")
    }

    @Test func foldersWithSimilarNamesAreLeftAlone() {
        var h = visited(URL(fileURLWithPath: "/x/bc"), a)
        h.relocate(b, to: nil)
        #expect(h.back?.path == "/x/bc")
    }

    /// Without the folder between, Back would seem to do nothing.
    @Test func lostFoldersAreSkippedAndLeaveNoRepeats() {
        var h = visited(a, b, a, c)
        h.goBack()
        h.relocate(b, to: nil)
        #expect(h.current == a && h.back == nil && h.forward == nil)
    }

    /// Its window is still showing it.
    @Test func theCurrentFolderStaysEvenIfLost() {
        var h = visited(a, b)
        h.relocate(b, to: nil)
        #expect(h.current == b && h.back == a)
    }
}
