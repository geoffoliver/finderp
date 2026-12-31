import Foundation
import Testing
@testable import FinderpCore

@Suite struct WindowStateStoreTests {
    func state(_ x: Double) -> FolderViewState { FolderViewState(frame: CGRect(x: x, y: 1, width: 300, height: 200)) }

    @Test func foldersWithTheSameNameKeepSeparateState() async throws {
        let t = try TemporaryFolder()
        let a = try #require(FolderKey.resolve(t.folder("a/Same")))
        let b = try #require(FolderKey.resolve(t.folder("b/Same")))
        #expect(a != b)
        let file = t.url.appendingPathComponent("state/state.json")
        let store = WindowStateStore(file: file)
        await store.set(state(1), for: a)
        await store.set(state(2), for: b)
        await store.flush()
        let reread = WindowStateStore(file: file)
        #expect(await reread.state(for: a) == state(1))
        #expect(await reread.state(for: b) == state(2))
    }
    @Test func sameFolderGivesSameKeyWithOrWithoutTrailingSlash() throws {
        let t = try TemporaryFolder()
        let f = try t.folder("f")
        #expect(FolderKey.resolve(f) == FolderKey.resolve(URL(fileURLWithPath: f.path, isDirectory: false)))
    }
    @Test func damagedFileIsSetAsideNotLost() async throws {
        let t = try TemporaryFolder()
        let file = t.url.appendingPathComponent("state.json")
        try Data("not json".utf8).write(to: file)
        let store = WindowStateStore(file: file)
        let key = FolderKey(volume: "v", path: "/p")
        #expect(await store.state(for: key) == nil)
        await store.set(state(3), for: key)
        await store.flush()
        #expect(await WindowStateStore(file: file).state(for: key) == state(3))
        #expect(try String(contentsOf: t.url.appendingPathComponent("state.json.damaged"), encoding: .utf8) == "not json")
    }
    @Test func popUpWindowsAreSavedAndOldFilesStillLoad() async throws {
        var new = state(4)
        new.popUp = PopUpPlace(tabX: 50, bottom: 0, content: CGSize(width: 300, height: 200), isOpen: false, tabOffset: 40)
        let data = try JSONEncoder().encode(new)
        #expect(try JSONDecoder().decode(FolderViewState.self, from: data) == new)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Before tabs could be part of the way along.
        var popUp = try #require(old["popUp"] as? [String: Any])
        popUp["tabOffset"] = nil
        old["popUp"] = popUp
        #expect(try JSONDecoder().decode(FolderViewState.self, from: JSONSerialization.data(withJSONObject: old)).popUp == PopUpPlace(tabX: 50, bottom: 0, content: CGSize(width: 300, height: 200), isOpen: false))
        old["popUp"] = nil
        #expect(try JSONDecoder().decode(FolderViewState.self, from: JSONSerialization.data(withJSONObject: old)) == state(4))
    }
    @Test func expandedFoldersAreSaved() async throws {
        let t = try TemporaryFolder()
        let file = t.url.appendingPathComponent("state.json"), key = FolderKey(volume: "v", path: "/p")
        var expanded = state(1)
        expanded.expandedFolders = ["a", "a/b"]
        let store = WindowStateStore(file: file)
        await store.set(expanded, for: key)
        await store.flush()
        #expect(await WindowStateStore(file: file).state(for: key)?.expandedFolders == ["a", "a/b"])
    }
    @Test func stateSavedBeforeFoldersCouldExpandStillLoads() async throws {
        let t = try TemporaryFolder()
        let file = t.url.appendingPathComponent("state.json")
        let old = #"{"v|/p":{"frame":[[1,1],[300,200]],"isShaded":false,"sort":{"ascending":true,"key":"name"},"viewMode":"list"}}"#
        try Data(old.utf8).write(to: file)
        let loaded = try #require(await WindowStateStore(file: file).state(for: FolderKey(volume: "v", path: "/p")))
        #expect(loaded.viewMode == .list && loaded.expandedFolders == nil && loaded.arrangement == nil && loaded.iconPlaces == nil)
    }
    @Test func iconPlacesAreSaved() async throws {
        let t = try TemporaryFolder()
        let file = t.url.appendingPathComponent("state.json"), key = FolderKey(volume: "v", path: "/p")
        var placed = state(1)
        placed.viewMode = .smallIcons
        placed.arrangement = .free
        placed.iconPlaces = ["a.txt": CGPoint(x: 1.25, y: 3)]
        let store = WindowStateStore(file: file)
        await store.set(placed, for: key)
        await store.flush()
        #expect(await WindowStateStore(file: file).state(for: key) == placed)
    }
}
