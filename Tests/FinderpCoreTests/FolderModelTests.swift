import Foundation
import Synchronization
import Testing
@testable import FinderpCore

@MainActor @Suite struct FolderModelTests {
    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }

    @Test func loadsSortedItems() async throws {
        let t = try TemporaryFolder()
        try t.file("b"); try t.file("a")
        let model = FolderModel(url: t.url)
        model.reload()
        try await wait("never loaded") { model.phase == .loaded }
        #expect(model.items.map(\.name) == ["a", "b"])
        model.sortOrder = FolderSort(key: .name, ascending: false)
        #expect(model.items.map(\.name) == ["b", "a"])
    }

    @Test func refreshKeepsOldItemsUntilNewOnesAreReady() async throws {
        let t = try TemporaryFolder()
        try t.file("a")
        let model = FolderModel(url: t.url)
        model.reload()
        try await wait("never loaded") { model.phase == .loaded }
        var sawEmpty = false
        model.onChange = { if model.items.isEmpty { sawEmpty = true } }
        try t.file("b")
        model.reload()
        try await wait("never refreshed") { model.items.count == 2 }
        #expect(!sawEmpty)
    }

    @Test func failureIsReportedAndRetryWorks() async throws {
        let t = try TemporaryFolder()
        let url = t.url.appendingPathComponent("later")
        let model = FolderModel(url: url)
        model.reload()
        try await wait("never failed") { if case .failed = model.phase { true } else { false } }
        try t.folder("later")
        model.reload()
        try await wait("never recovered") { model.phase == .loaded }
    }

    @Test func reloadsDuringALoadDoNotPileUp() async throws {
        let t = try TemporaryFolder()
        try t.file("a")
        let reads = Mutex(0)
        let model = FolderModel(url: t.url, loader: DirectoryLoader { url in
            reads.withLock { $0 += 1 }
            usleep(100_000)
            return try FileItem(url: url)
        })
        for _ in 0..<10 { model.reload() }
        try await wait("never loaded") { model.phase == .loaded && !model.isBusy }
        #expect(reads.withLock { $0 } == 2)
    }

    @Test func watcherSeesAFileAddedElsewhere() async throws {
        let t = try TemporaryFolder()
        let model = FolderModel(url: t.url)
        model.start()
        try await wait("never loaded") { model.phase == .loaded }
        try await Task.sleep(for: .milliseconds(300))
        try t.file("new")
        try await wait("change not noticed") { model.items.map(\.name) == ["new"] }
        model.stop()
    }
}
