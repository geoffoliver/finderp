import Foundation
import Testing
@testable import FinderpCore

/// A pretend Trash, with a second disk that has one too.
@Suite @MainActor struct TrashTests {
    let t: TemporaryFolder, home: URL, other: URL, trash: TrashPlace

    init() throws {
        t = try TemporaryFolder()
        home = try t.folder("home/.Trash")
        other = try t.folder("Disk/.Trashes/501")
        trash = TrashPlace(folder: home, others: { [other] in [other] })
    }

    func names(_ loader: DirectoryLoader) async throws -> [String] { try await loader.loadAll(home).map { String($0.url.standardizedFileURL.path.dropFirst(t.url.path.count + 1)) }.sorted() }

    @Test func theTrashOfEveryDiskIsShownAsOne() async throws {
        for name in ["home/.Trash/a", "home/.Trash/same", "Disk/.Trashes/501/same", "Disk/.Trashes/501/b"] { try t.file(name) }
        #expect(try await names(DirectoryLoader(trash: trash)) == ["Disk/.Trashes/501/b", "Disk/.Trashes/501/same", "home/.Trash/a", "home/.Trash/same"])
        // Only the Trash itself, not a folder in it.
        let inside = try t.folder("home/.Trash/folder")
        #expect(try await DirectoryLoader(trash: trash).loadAll(inside).isEmpty)
    }

    @Test func anotherDisksUnreadableTrashIsLeftOut() async throws {
        try t.file("home/.Trash/a")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: other.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: other.path) }
        #expect(try await names(DirectoryLoader(trash: trash)) == ["home/.Trash/a"])
        let gone = TrashPlace(folder: home, others: { [t] in [t.url.appendingPathComponent("gone")] })
        #expect(try await names(DirectoryLoader(trash: gone)) == ["home/.Trash/a"])
    }

    @Test func anUnreadableTrashSaysSo() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: home.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path) }
        let model = FolderModel(url: home, loader: DirectoryLoader(trash: trash))
        model.start(watching: false)
        for _ in 0..<500 where model.phase == .loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.phase == .failed(message: "You don’t have permission to open the Trash.", isPermission: true))
    }

    /// Two disks can each have a folder of the same name in the Trash.
    @Test func foldersWithOneNameExpandSeparately() async throws {
        for name in ["home/.Trash/same", "Disk/.Trashes/501/same"] { _ = try t.folder(name) }
        try t.file("home/.Trash/same/first")
        try t.file("Disk/.Trashes/501/same/second")
        let loader = DirectoryLoader(trash: trash), tree = FolderTree(root: FolderModel(url: home, loader: loader), loader: loader)
        tree.start()
        defer { tree.stop() }
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) } }
        try await wait { tree.topNodes.count == 2 }
        // Whichever is listed first, the other must not take its place.
        for (place, inside) in [(home, "first"), (other, "second")] {
            let node = try #require(tree.topNodes.first { $0.item?.url.standardizedFileURL.path.hasPrefix(place.path) == true })
            tree.expand([node])
            try await wait { tree.visibleNodes.count == 3 }
            for _ in 0..<2 {
                tree.reload()
                try await wait { !tree.isBusy }
            }
            #expect(node.isExpanded && tree.topNodes.contains { $0 === node } && tree.topNodes.count { $0.isExpanded } == 1)
            #expect(tree.visibleNodes.compactMap(\.item?.name).sorted() == [inside, "same", "same"].sorted())
            tree.collapse([node])
        }
    }

    @Test func whatIsInTheTrash() {
        #expect(trash.isTrash(home) && !trash.isTrash(other) && !trash.isTrash(home.appendingPathComponent("a")))
        for url in [home, home.appendingPathComponent("a/b"), other, other.appendingPathComponent("a")] { #expect(trash.contains(url), "\(url.path)") }
        for url in [t.url, home.deletingLastPathComponent(), t.url.appendingPathComponent("home/.Trash 2")] { #expect(!trash.contains(url), "\(url.path)") }
        #expect(TrashPlace.system.folder.path == NSHomeDirectory() + "/.Trash")
    }

    @Test func undoingATrashOrAReplacementNeedsTheTrash() async throws {
        let b = try Bench()
        #expect(try #require(await b.run(.trash([try b.write("in/a")])).undo).needsTrash)
        #expect(try #require(await b.run(.duplicate([try b.write("in/b")])).undo).needsTrash == false)
    }
}
