import Foundation
import Synchronization
import Testing
@testable import FinderpCore

@MainActor @Suite struct FolderTreeTests {
    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }

    /// Each row as its name after one dot per level.
    func outline(_ tree: FolderTree) -> [String] {
        tree.rows.map { String(repeating: ".", count: $0.depth) + ($0.item?.name ?? "[note]") }
    }

    func node(_ name: String, _ tree: FolderTree) throws -> FolderTree.Node {
        try #require(tree.visibleNodes.first { $0.item?.name == name })
    }

    func open(_ t: TemporaryFolder, expanded: [String] = [], loader: DirectoryLoader = DirectoryLoader(), deepLimit: Int = 2000) async throws -> FolderTree {
        let tree = FolderTree(root: FolderModel(url: t.url, loader: loader), expanded: expanded, loader: loader, deepLimit: deepLimit)
        tree.start()
        try await wait("never loaded") { tree.root.phase == .loaded }
        return tree
    }

    @Test func expandingShowsTheContentsIndented() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b"); try t.file("a/b/deep"); try t.file("a/x"); try t.file("z")
        let tree = try await open(t)
        #expect(outline(tree) == ["a", "z"])
        tree.expand([try node("a", tree)])
        try await wait("a never opened") { outline(tree) == ["a", ".b", ".x", "z"] }
        tree.expand([try node("b", tree)])
        try await wait("b never opened") { outline(tree) == ["a", ".b", "..deep", ".x", "z"] }
        #expect(tree.expandedFolders == ["a", "a/b"])
        tree.stop()
    }

    @Test func collapsingRemembersFoldersInside() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b"); try t.file("a/b/deep")
        let tree = try await open(t, expanded: ["a", "a/b"])
        try await wait("not restored") { outline(tree) == ["a", ".b", "..deep"] }
        tree.collapse([try node("a", tree)])
        #expect(outline(tree) == ["a"])
        tree.expand([try node("a", tree)])
        try await wait("b forgotten") { outline(tree) == ["a", ".b", "..deep"] }
        tree.collapse([try node("a", tree)], deep: true)
        #expect(tree.expandedFolders.isEmpty)
        tree.stop()
    }

    @Test func deepExpansionOpensEverythingInside() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b/c/d"); try t.file("a/b/c/d/e"); try t.folder("other/inside")
        let tree = try await open(t)
        tree.expand([try node("a", tree)], deep: true)
        try await wait("not all open") { outline(tree) == ["a", ".b", "..c", "...d", "....e", "other"] }
        tree.stop()
    }

    @Test func deepExpansionStopsAtItsLimit() async throws {
        let t = try TemporaryFolder()
        for i in 0..<20 { try t.folder("a/f\(i)/g") }
        let tree = try await open(t, deepLimit: 5)
        var limited = false
        tree.onDeepLimit = { limited = true }
        tree.expand([try node("a", tree)], deep: true)
        try await wait("limit not reported") { limited }
        #expect(tree.expandedFolders.count <= 5)
        tree.stop()
    }

    @Test func packagesAliasesAndFilesDoNotExpand() async throws {
        let t = try TemporaryFolder()
        try t.folder("Some.app/Contents"); try t.folder("real"); try t.symlink("link", to: "real"); try t.file("file")
        let tree = try await open(t)
        #expect(tree.visibleNodes.filter(\.isExpandable).compactMap { $0.item?.name } == ["real"])
        tree.expand(tree.visibleNodes)
        #expect(tree.expandedFolders == ["real"])
        tree.stop()
    }

    @Test func contentsSortWithTheList() async throws {
        let t = try TemporaryFolder()
        try t.folder("a"); try t.file("a/1"); try t.file("a/2"); try t.file("z")
        let tree = try await open(t, expanded: ["a"])
        try await wait("not restored") { outline(tree) == ["a", ".1", ".2", "z"] }
        tree.sortOrder = FolderSort(key: .name, ascending: false)
        #expect(outline(tree) == ["z", "a", ".2", ".1"])
        tree.stop()
    }

    @Test func unreadableFolderSaysSo() async throws {
        let t = try TemporaryFolder()
        let locked = try t.folder("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let tree = try await open(t)
        tree.expand([try node("locked", tree)])
        try await wait("no explanation") { tree.rows.count == 2 }
        #expect(tree.rows.last?.depth == 1)
        guard case .failed(let text) = tree.rows.last?.note else { Issue.record("not a failure"); return }
        #expect(text.contains("permission"))
        tree.stop()
    }

    @Test func slowFolderSaysItIsLoadingAndCollapsingCancels() async throws {
        let t = try TemporaryFolder()
        try t.folder("slow")
        for i in 0..<100 { try t.file("slow/\(i)") }
        let reads = Mutex(0)
        let loader = DirectoryLoader { url in
            if url.path.contains("/slow/") { reads.withLock { $0 += 1 }; usleep(20_000) }
            return try FileItem(url: url)
        }
        let tree = try await open(t, loader: loader)
        let began = ContinuousClock.now
        tree.expand([try node("slow", tree)])
        #expect(ContinuousClock.now - began < .milliseconds(100))
        try await wait("no loading note") { tree.rows.last?.note == .loading }
        tree.collapse([try node("slow", tree)])
        #expect(outline(tree) == ["slow"])
        try await Task.sleep(for: .milliseconds(100))
        let after = reads.withLock { $0 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(reads.withLock { $0 } == after && after < 100)
        tree.stop()
    }

    @Test func changesInsideExpandedFoldersAppear() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b")
        let tree = try await open(t, expanded: ["a", "a/b"])
        try await wait("not restored") { outline(tree) == ["a", ".b"] && !tree.isBusy }
        try await Task.sleep(for: .milliseconds(400))
        let kept = try node("b", tree)
        try t.file("a/b/new")
        try await wait("change not noticed") { outline(tree) == ["a", ".b", "..new"] }
        #expect(try node("b", tree) === kept)
        tree.stop()
    }

    @Test func deletedFoldersAreForgottenButUnavailableOnesAreNot() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b"); try t.folder("c")
        let tree = try await open(t, expanded: ["a", "a/b", "c"])
        try await wait("not restored") { outline(tree) == ["a", ".b", "c"] && !tree.isBusy }
        try FileManager.default.removeItem(at: t.url.appendingPathComponent("c"))
        try await wait("still listed") { outline(tree) == ["a", ".b"] }
        #expect(tree.expandedFolders == ["a", "a/b"])
        let away = t.url.appendingPathExtension("away")
        try FileManager.default.moveItem(at: t.url, to: away)
        try await wait("never failed") { if case .failed = tree.root.phase { true } else { false } }
        #expect(tree.expandedFolders == ["a", "a/b"])
        try FileManager.default.moveItem(at: away, to: t.url)
        tree.reload()
        try await wait("not reopened") { outline(tree) == ["a", ".b"] }
        tree.stop()
    }

    @Test func suspendedTreesKeepOnlyTheirPlaces() async throws {
        let t = try TemporaryFolder()
        try t.folder("a"); try t.file("a/x")
        let tree = try await open(t, expanded: ["a"])
        try await wait("not restored") { outline(tree) == ["a", ".x"] }
        tree.showsExpanded = false
        #expect(outline(tree) == ["a"] && tree.expandedFolders == ["a"])
        tree.showsExpanded = true
        try await wait("not reopened") { outline(tree) == ["a", ".x"] }
        tree.stop()
        #expect(tree.expandedFolders == ["a"])
    }

    @Test func theStartupDiskStaysExpandedInTheComputer() async throws {
        let tree = FolderTree(root: FolderModel(url: FolderPath.computer))
        tree.start()
        try await wait("never loaded") { tree.root.phase == .loaded }
        let disk = try #require(tree.visibleNodes.first { $0.item?.url.path == "/" })
        tree.expand([disk])
        try await wait("never opened") { tree.visibleNodes.contains { $0.item?.url.path == "/Users" } }
        let saved = tree.expandedFolders
        #expect(saved.count == 1)
        tree.reload()
        try await wait("still busy") { !tree.isBusy }
        #expect(tree.expandedFolders == saved)
        #expect(tree.root.space == nil)
        tree.stop()
    }

    @Test func itemsAreFoundInAnyExpandedFolder() async throws {
        let t = try TemporaryFolder()
        try t.folder("a"); try t.file("a/x"); try t.file("z")
        let tree = try await open(t, expanded: ["a"])
        try await wait("not restored") { outline(tree) == ["a", ".x", "z"] }
        let urls = Set(tree.rows.filter { $0.item?.kind == .document }.compactMap { $0.item?.url })
        #expect(tree.items(at: urls).map(\.name) == ["x", "z"])
        tree.stop()
    }

    @Test func aRenamedFolderStaysExpanded() async throws {
        let t = try TemporaryFolder()
        let old = try t.folder("a"); try t.folder("a/b"); try t.file("a/b/deep")
        let tree = try await open(t, expanded: ["a", "a/b"])
        try await wait("not restored") { outline(tree) == ["a", ".b", "..deep"] }
        let new = t.url.appendingPathComponent("c")
        try FileManager.default.moveItem(at: old, to: new)
        tree.relocate(old, to: new)
        tree.refresh([t.url.path])
        try await wait("collapsed") { outline(tree) == ["c", ".b", "..deep"] }
        #expect(tree.expandedFolders == ["c", "c/b"])
        tree.stop()
    }

    /// Sorting, folder sizes and free space all show the old list again.
    @Test func showingTheOldListAgainDoesNotCollapseARenamedFolder() async throws {
        let t = try TemporaryFolder()
        let old = try t.folder("a"); try t.file("a/x")
        let tree = try await open(t, expanded: ["a"])
        try await wait("not restored") { outline(tree) == ["a", ".x"] && !tree.isBusy }
        let new = t.url.appendingPathComponent("c")
        try FileManager.default.moveItem(at: old, to: new)
        tree.relocate(old, to: new)
        tree.root.onChange?()
        #expect(tree.expandedFolders == ["c"])
        tree.refresh([t.url.path])
        try await wait("collapsed") { outline(tree) == ["c", ".x"] }
        tree.stop()
    }

    /// A reading that began before the rename does not have the new name.
    @Test func aReadingAlreadyUnderWayDoesNotCollapseARenamedFolder() async throws {
        let t = try TemporaryFolder(), isHeld = Mutex(false), started = Mutex(false), hold = DispatchSemaphore(value: 0)
        let old = try t.folder("a"); try t.file("a/x")
        let loader = DirectoryLoader { url in
            let item = try FileItem(url: url)
            if url.lastPathComponent == "a", isHeld.withLock({ $0 }) {
                started.withLock { $0 = true }
                hold.wait()
            }
            return item
        }
        let tree = try await open(t, expanded: ["a"], loader: loader)
        try await wait("not restored") { outline(tree) == ["a", ".x"] && !tree.isBusy }
        // Lets the catch-up reading after watching starts go by.
        try await Task.sleep(for: .milliseconds(600))
        isHeld.withLock { $0 = true }
        // Something to notice, since a reading with no news is ignored.
        try t.file("z")
        tree.root.reload()
        try await wait("never read") { started.withLock { $0 } }
        isHeld.withLock { $0 = false }
        let new = t.url.appendingPathComponent("c")
        try FileManager.default.moveItem(at: old, to: new)
        tree.relocate(old, to: new)
        tree.refresh([t.url.path])
        hold.signal()
        try await wait("collapsed") { outline(tree) == ["c", ".x", "z"] }
        #expect(tree.expandedFolders == ["c"])
        tree.stop()
    }

    @Test func hiddenItemsComeAndGoInEveryExpandedFolder() async throws {
        let t = try TemporaryFolder()
        try t.folder("a"); try t.file("a/.x"); try t.file("a/y"); try t.folder(".b"); try t.file(".b/z")
        let tree = try await open(t, expanded: ["a"])
        try await wait("not restored") { outline(tree) == ["a", ".y"] }
        tree.showsHidden = true
        try await wait("not shown") { outline(tree) == [".b", "a", "..x", ".y"] }
        // Folders expanded from now on follow it too.
        tree.expand([try node(".b", tree)])
        try await wait("not expanded") { outline(tree) == [".b", ".z", "a", "..x", ".y"] }
        tree.showsHidden = false
        try await wait("not hidden") { outline(tree) == ["a", ".y"] }
        tree.stop()
    }

    @Test func onlyTheNamedFoldersAreReadAgain() async throws {
        let t = try TemporaryFolder(), reads = Mutex<[String]>([])
        try t.folder("a"); try t.file("a/x"); try t.folder("b"); try t.file("b/y")
        let loader = DirectoryLoader { url in
            reads.withLock { $0.append(url.lastPathComponent) }
            return try FileItem(url: url)
        }
        let tree = try await open(t, expanded: ["a", "b"], loader: loader)
        try await wait("not restored") { outline(tree) == ["a", ".x", "b", ".y"] && !tree.isBusy }
        // Lets the catch-up reading after watching starts go by.
        try await Task.sleep(for: .milliseconds(600))
        reads.withLock { $0 = [] }
        tree.refresh([t.url.appendingPathComponent("a").path])
        try await wait("not read") { !tree.isBusy && reads.withLock { !$0.isEmpty } }
        #expect(reads.withLock { $0 } == ["x"])
        tree.stop()
    }
}

@Suite struct FolderWatcherTests {
    @Test func changedPathsAreMeasuredFromTheWatchedFolder() {
        #expect(FolderWatcher.path("/a/b/", from: "/a/b") == "")
        #expect(FolderWatcher.path("/a/b/c/d/", from: "/a/b") == "c/d")
        #expect(FolderWatcher.path("/a/bc", from: "/a/b") == nil)
        #expect(FolderWatcher.path("/", from: "/") == "")
        #expect(FolderWatcher.path("/Users/x/", from: "/") == "Users/x")
        #expect(FolderWatcher.path("/System/Volumes/Data/Users/x/", from: "/Users") == "x")
    }
}
