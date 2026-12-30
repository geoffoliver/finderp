import Foundation
import Testing
@testable import FinderpCore

/// What the app is told about changes, so that windows can keep up.
@Suite struct RelocationTests {
    @Test func renamingSaysWhereTheItemWent() async throws {
        let b = try Bench(), old = try b.t.folder("old")
        let record = try #require(await b.run(.rename(old, to: "new")).undo)
        #expect(record.relocations.map(\.old.path) == [old.path])
        #expect(record.relocations.map(\.new?.path) == [b.url("new").path])
        #expect(record.folders == [b.t.url.path])
        let undone = try #require(await b.run(.undo(record)).undo)
        #expect(undone.relocations.map(\.old.path) == [b.url("new").path])
        #expect(undone.relocations.map(\.new?.path) == [old.path])
    }

    @Test func trashedItemsAreGone() async throws {
        let b = try Bench(), file = try b.write("inside/file")
        let record = try #require(await b.run(.trash([file])).undo)
        #expect(record.relocations.map(\.old.path) == [file.path])
        #expect(record.relocations.map(\.new) == [nil])
        #expect(record.folders.contains(b.url("inside").path))
    }

    @Test func onlyWhatWasReallyDeletedIsGone() async throws {
        let b = try Bench(), file = try b.write("inside/file"), missing = b.url("other/missing")
        let result = await b.run(.deletePermanently([file, missing]))
        #expect(result.deleted == [file])
        #expect(result.relocations.map(\.old) == [file] && result.relocations.map(\.new) == [nil])
        #expect(result.foldersToRead == [b.url("inside").path, b.url("other").path])
    }

    @Test func newItemsHaveNotMoved() async throws {
        let b = try Bench()
        let record = try #require(await b.run(.newFolder(in: b.t.url)).undo)
        #expect(record.relocations.isEmpty)
        #expect(record.folders == [b.t.url.path])
    }

    @Test func aRenamedFolderKeepsItsWindowStateAndThatOfFoldersInside() async throws {
        let t = try TemporaryFolder()
        let old = try t.folder("old"), inside = try t.folder("old/inside"), similar = try t.folder("old too")
        func state(_ x: Double) -> FolderViewState { FolderViewState(frame: CGRect(x: x, y: 1, width: 300, height: 200)) }
        let store = WindowStateStore(file: t.url.appendingPathComponent("state.json"))
        for (i, folder) in [old, inside, similar].enumerated() { await store.set(state(Double(i)), for: try #require(FolderKey.resolve(folder))) }
        let new = t.url.appendingPathComponent("new")
        try FileManager.default.moveItem(at: old, to: new)
        await store.relocate(old, to: new)
        #expect(await store.state(for: try #require(FolderKey.resolve(new))) == state(0))
        #expect(await store.state(for: try #require(FolderKey.resolve(new.appendingPathComponent("inside")))) == state(1))
        #expect(await store.state(for: try #require(FolderKey.resolve(similar))) == state(2))
    }
}
