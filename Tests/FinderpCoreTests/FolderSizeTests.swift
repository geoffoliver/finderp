import Foundation
import Synchronization
import Testing
@testable import FinderpCore

@Suite struct FolderMeasureTests {
    func size(_ url: URL, mounts: [MountedDisks.Mount] = []) -> Int64? { FolderSizer.measure(url, mounts: mounts, cancelled: CancelFlag()) }

    @Test func everythingInsideCounts() throws {
        let t = try TemporaryFolder(), a = try t.folder("a")
        try t.file("a/one", bytes: 10); try t.file("a/.hidden", bytes: 200)
        try t.folder("a/b/c.app/Contents"); try t.file("a/b/c.app/Contents/x", bytes: 3000)
        try t.folder("empty")
        #expect(size(a) == 3210)
        #expect(size(t.url.appendingPathComponent("empty")) == 0)
    }

    @Test func linksAreNotFollowed() throws {
        let t = try TemporaryFolder(), a = try t.folder("a")
        try t.folder("big"); try t.file("big/file", bytes: 50_000)
        try t.symlink("a/link", to: "../big")
        #expect((1..<1000).contains(try #require(size(a))))
    }

    @Test func aFileWithTwoNamesCountsOnce() throws {
        let t = try TemporaryFolder(), a = try t.folder("a"), one = try t.file("a/one", bytes: 1000)
        try FileManager.default.linkItem(at: one, to: a.appendingPathComponent("two"))
        #expect(size(a) == 1000)
    }

    /// Looking at a lost server would wait for it.
    @Test func disksInsideAreLeftOut() throws {
        let t = try TemporaryFolder(), a = try t.folder("a")
        try t.file("a/one", bytes: 10); try t.folder("a/share"); try t.file("a/share/x", bytes: 500)
        // The system's list has real paths, and Foundation leaves "/private" out of them.
        let real = try #require(realpath(a.path, nil))
        defer { free(real) }
        for isLocal in [true, false] {
            #expect(size(a, mounts: [.init(path: String(cString: real) + "/share", source: "x", isLocal: isLocal, isShown: true)]) == 10)
        }
    }

    @Test func aFolderOnAServerIsNotMeasured() throws {
        let t = try TemporaryFolder(), a = try t.folder("a")
        #expect(size(a, mounts: [.init(path: t.url.path, source: "//nas/x", isLocal: false, isShown: true)]) == nil)
    }

    @Test func aFolderThatCannotBeReadHasNoSize() throws {
        let t = try TemporaryFolder(), a = try t.folder("a")
        #expect(size(t.url.appendingPathComponent("missing")) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: a.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: a.path) }
        #expect(size(a) == nil)
    }

    @Test func aCancelledMeasurementHasNoSize() throws {
        let t = try TemporaryFolder(), flag = CancelFlag()
        try t.file("one", bytes: 10)
        flag.set()
        #expect(FolderSizer.measure(t.url, mounts: [], cancelled: flag) == nil)
    }
}

/// Measures as told, and holds each measurement until released.
private final class PretendMeasure: Sendable {
    struct State { var asked: [String] = [], running = 0, most = 0, cancelled = 0, isHeld = false, sizes: [String: Int64] = [:] }
    let state = Mutex(State())
    var asked: [String] { state.withLock { $0.asked } }
    init(held: Bool = false, _ sizes: [String: Int64] = [:]) { state.withLock { $0.isHeld = held; $0.sizes = sizes } }

    func loader(pause: Duration = .milliseconds(1)) -> DirectoryLoader {
        var loader = DirectoryLoader()
        loader.measurePause = pause
        loader.measure = { url, _, cancelled in
            let name = url.lastPathComponent
            self.state.withLock { $0.asked.append(name); $0.running += 1; $0.most = max($0.most, $0.running) }
            let end = Date(timeIntervalSinceNow: 20)
            while self.state.withLock({ $0.isHeld }), !cancelled.isSet, Date() < end { usleep(2000) }
            return self.state.withLock {
                $0.running -= 1
                if cancelled.isSet { $0.cancelled += 1; return nil }
                return $0.sizes[name] ?? 1
            }
        }
        return loader
    }
}

@MainActor @Suite struct FolderSizeTests {
    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }
    func open(_ t: TemporaryFolder, sort: FolderSort = FolderSort(), expanded: [String] = [], loader: DirectoryLoader = DirectoryLoader(), sizes: Bool = true) async throws -> FolderTree {
        let tree = FolderTree(root: FolderModel(url: t.url, sortOrder: sort, loader: loader), expanded: expanded, loader: loader)
        tree.sizesFolders = sizes
        tree.start()
        try await wait("never loaded") { tree.root.phase == .loaded }
        return tree
    }
    func size(_ name: String, _ tree: FolderTree) -> Int64? { tree.visibleNodes.first { $0.item?.name == name }?.item?.sizeToShow }

    @Test func foldersShowTheirSizesOnlyWhenAsked() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure(["a": 70, "b": 30])
        try t.folder("a/b"); try t.file("z", bytes: 5)
        let tree = try await open(t, expanded: ["a"], loader: measure.loader(), sizes: false)
        try await wait("not restored") { tree.rows.count == 3 && !tree.isBusy }
        try await Task.sleep(for: .milliseconds(300))
        #expect(measure.asked.isEmpty && size("a", tree) == nil)
        tree.sizesFolders = true
        try await wait("no sizes") { size("a", tree) == 70 && size("b", tree) == 30 }
        #expect(size("z", tree) == 5)
        tree.sizesFolders = false
        #expect(size("a", tree) == nil && size("b", tree) == nil && size("z", tree) == 5)
        tree.stop()
    }

    @Test func foldersAreSortedByTheirSizes() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure(["a": 10, "b": 3000])
        try t.folder("a"); try t.folder("b"); try t.file("c", bytes: 500)
        let tree = try await open(t, sort: FolderSort(key: .size, ascending: false), loader: measure.loader())
        try await wait("not sorted") { tree.rows.map { $0.item?.name } == ["b", "c", "a"] }
        // A new reading keeps what is known.
        tree.root.reload()
        try await wait("still busy") { !tree.isBusy }
        #expect(tree.rows.map { $0.item?.name } == ["b", "c", "a"])
        tree.stop()
    }

    @Test func onlyTwoAreMeasuredAtOnceInTheOrderListed() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure(held: true)
        for name in ["a", "b", "c", "d", "e"] { try t.folder(name) }
        try t.symlink("link", to: "a")
        let tree = try await open(t, loader: measure.loader())
        try await wait("never began") { measure.asked.count == 2 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(measure.asked.sorted() == ["a", "b"])
        measure.state.withLock { $0.isHeld = false }
        try await wait("not all measured") { ["a", "b", "c", "d", "e"].allSatisfy { size($0, tree) == 1 } }
        #expect(measure.state.withLock { $0.most } == 2 && !measure.asked.contains("link"))
        tree.stop()
    }

    @Test func closingAWindowStopsMeasuring() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure(held: true)
        for name in ["a", "b", "c"] { try t.folder(name) }
        let tree = try await open(t, loader: measure.loader())
        try await wait("never began") { measure.asked.count == 2 }
        tree.stop()
        try await wait("not stopped") { measure.state.withLock { $0.cancelled } == 2 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(measure.asked.count == 2)
    }

    @Test func collapsingStopsMeasuringWhatWasInside() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure()
        try t.folder("a/inside")
        let tree = try await open(t, loader: measure.loader())
        try await wait("never measured") { size("a", tree) == 1 }
        measure.state.withLock { $0.isHeld = true }
        let a = try #require(tree.visibleNodes.first)
        tree.expand([a])
        try await wait("never began") { measure.asked.contains("inside") }
        tree.collapse([a])
        try await wait("not stopped") { measure.state.withLock { $0.cancelled } == 1 }
        tree.stop()
    }

    @Test func aChangeDeepInsideIsMeasuredAgain() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b/c"); try t.file("a/b/c/one", bytes: 100); try t.folder("other")
        var loader = DirectoryLoader()
        loader.measurePause = .milliseconds(1)
        let tree = try await open(t, loader: loader)
        try await wait("never measured") { size("a", tree) == 100 && size("other", tree) == 0 }
        // Lets watching begin.
        try await Task.sleep(for: .milliseconds(600))
        try t.file("a/b/c/two", bytes: 11)
        try await wait("not measured again") { size("a", tree) == 111 }
        tree.stop()
    }

    /// Some folders, such as a home folder, never stop changing.
    @Test func aBusyFolderIsNotMeasuredConstantly() async throws {
        let t = try TemporaryFolder(), measure = PretendMeasure()
        try t.folder("a/b")
        let tree = try await open(t, loader: measure.loader(pause: .seconds(60)))
        try await wait("never measured") { size("a", tree) == 1 }
        try await Task.sleep(for: .milliseconds(600))
        for i in 0..<4 {
            try t.file("a/b/\(i)")
            try await Task.sleep(for: .milliseconds(400))
        }
        #expect(measure.asked == ["a"] && size("a", tree) == 1)
        tree.stop()
    }

    @Test func foldersOnServersAreNeverMeasured() async throws {
        let server = try PretendServer(), measure = PretendMeasure()
        try server.t.folder("a/b")
        var loader = server.loader()
        loader.measure = measure.loader().measure
        let tree = try await open(server.t, expanded: ["a"], loader: loader)
        try await wait("not restored") { tree.rows.count == 2 && !tree.isBusy }
        try await Task.sleep(for: .milliseconds(300))
        #expect(measure.asked.isEmpty && size("a", tree) == nil)
        tree.stop()
    }
}
