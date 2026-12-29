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
}
