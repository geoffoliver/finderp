import Foundation
import Synchronization
import Testing
@testable import FinderpCore

/// A folder that Finderp is told is a server, which can stop answering, lose its
/// connection, or be disconnected by macOS.
final class PretendServer: Sendable {
    enum Trouble { case none, silent, lost }
    let t: TemporaryFolder
    private let trouble = Mutex(Trouble.none), mounted = Mutex(true)
    private let stuckReads = Mutex(0), hold = NSCondition()
    var stuck: Int { stuckReads.withLock { $0 } }

    init() throws { t = try TemporaryFolder() }

    func set(_ new: Trouble) {
        hold.lock()
        trouble.withLock { $0 = new }
        hold.broadcast()
        hold.unlock()
    }
    func setMounted(_ new: Bool) { mounted.withLock { $0 = new } }

    func loader(patience: Duration = .milliseconds(200)) -> DirectoryLoader {
        let top = t.url.path
        var loader = DirectoryLoader { url in
            // The system puts "/private" in front.
            if url.path.contains(top + "/") { try self.wait() }
            return try FileItem(url: url)
        }
        loader.patience = patience
        loader.mounts = { self.mounted.withLock { $0 } ? [.init(path: "/", source: "/dev/disk1", isLocal: true, isShown: true),
                                                          .init(path: top, source: "//geoff@nas/My%20Share", isLocal: false, isShown: true)] : [] }
        return loader
    }

    private func wait() throws {
        hold.lock()
        defer { hold.unlock() }
        if trouble.withLock({ $0 }) == .silent {
            stuckReads.withLock { $0 += 1 }
            // Ends by itself, so that a failing test cannot leave threads behind.
            let end = Date(timeIntervalSinceNow: 20)
            while trouble.withLock({ $0 }) == .silent, hold.wait(until: end) {}
            stuckReads.withLock { $0 -= 1 }
        }
        if trouble.withLock({ $0 }) == .lost { throw POSIXError(.ETIMEDOUT) }
    }
}

@MainActor @Suite struct SlowServerTests {
    let server: PretendServer
    init() throws {
        server = try PretendServer()
        try server.t.file("a"); try server.t.file("b")
    }

    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }
    func isDisconnected(_ model: FolderModel, trying: Bool = false) -> Bool {
        if case .disconnected(_, trying) = model.phase { true } else { false }
    }
    func loaded() async throws -> FolderModel {
        let model = FolderModel(url: server.t.url, loader: server.loader())
        model.reload()
        try await wait("never loaded") { model.phase == .loaded && !model.isBusy }
        return model
    }

    // MARK: No answer

    @Test func aSilentServerIsReportedAndRecoversByItself() async throws {
        server.set(.silent)
        let model = FolderModel(url: server.t.url, loader: server.loader())
        model.reload()
        #expect(model.phase == .loading)
        try await wait("never reported") { isDisconnected(model) }
        server.set(.none)
        try await wait("never recovered") { model.phase == .loaded }
        #expect(model.items.map(\.name) == ["a", "b"])
    }

    @Test func whatWasReadIsKept() async throws {
        let model = try await loaded()
        server.set(.silent)
        model.reload()
        try await wait("never reported") { isDisconnected(model) }
        #expect(model.items.map(\.name) == ["a", "b"])
        server.set(.lost)
        try await wait("still busy") { !model.isBusy }
        #expect(isDisconnected(model) && model.items.count == 2)
        server.set(.none)
        model.reload()
        try await wait("never recovered") { model.phase == .loaded }
    }

    /// Only asking for it starts another, or they would pile up.
    @Test func retryAbandonsAStuckReading() async throws {
        server.set(.silent)
        let model = FolderModel(url: server.t.url, loader: server.loader())
        model.reload()
        try await wait("never reported") { isDisconnected(model) }
        for _ in 0..<5 { model.reload() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.stuck == 1)
        model.retry()
        #expect(isDisconnected(model, trying: true))
        // Asking again changes nothing until that one gives up.
        model.retry()
        try await wait("not read again") { server.stuck == 2 }
        try await wait("never gave up") { isDisconnected(model) }
        #expect(server.stuck == 2)
        server.set(.none)
        try await wait("never recovered") { model.phase == .loaded && server.stuck == 0 }
    }

    @Test func aSlowServerThatKeepsAnsweringIsNotDisconnected() async throws {
        for i in 0..<8 { try server.t.file("slow\(i)") }
        let model = FolderModel(url: server.t.url, loader: {
            var loader = DirectoryLoader { usleep(150_000); return try FileItem(url: $0) }
            loader.mounts = server.loader().mounts
            loader.patience = .milliseconds(600)
            loader.heartbeat = .milliseconds(100)
            return loader
        }())
        var phases: Set<String> = []
        model.onChange = { phases.insert("\(model.phase)") }
        model.reload()
        try await wait("never loaded") { model.phase == .loaded }
        #expect(model.items.count == 10 && phases == ["loading", "loaded"])
    }

    @Test func localDisksAreGivenAllTheTimeTheyNeed() async throws {
        server.set(.silent)
        var loader = server.loader()
        loader.mounts = { [.init(path: "/", source: "/dev/disk1", isLocal: true, isShown: true)] }
        let model = FolderModel(url: server.t.url, loader: loader)
        model.reload()
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.phase == .loading)
        server.set(.none)
        try await wait("never loaded") { model.phase == .loaded }
    }

    // MARK: Lost

    /// Otherwise everything would turn into documents nobody could open.
    @Test func aConnectionLostPartwayIsNotAFolderOfUnknownItems() async throws {
        server.set(.lost)
        await #expect(throws: POSIXError.self) { try await server.loader().loadAll(server.t.url) }
        let model = FolderModel(url: server.t.url, loader: server.loader())
        model.reload()
        try await wait("never reported") { isDisconnected(model) }
    }

    @Test func aServerDroppedByMacOSIsNotAnEmptyFolder() async throws {
        let model = try await loaded()
        // macOS can leave the folder it was mounted on behind.
        try FileManager.default.removeItem(at: server.t.url.appendingPathComponent("a"))
        server.setMounted(false)
        model.reload()
        try await wait("never reported") { isDisconnected(model) }
        guard case .disconnected(let message, _) = model.phase else { return }
        #expect(message.contains("no longer connected") && model.items.count == 2)
        server.setMounted(true)
        model.reload()
        try await wait("never recovered") { model.phase == .loaded && model.items.count == 1 }
    }

    @Test func retryConnectsAgainButRefreshingNeverDoes() async throws {
        let asked = Mutex<[String]>([]), works = Mutex(false)
        let model = FolderModel(url: server.t.url, loader: server.loader())
        model.reconnect = { [server] url in
            asked.withLock { $0.append(url.absoluteString) }
            guard works.withLock({ $0 }) else { throw ServerError.unreachable }
            server.setMounted(true)
            return [server.t.url]
        }
        model.reload()
        try await wait("never loaded") { model.phase == .loaded && !model.isBusy }
        server.setMounted(false)
        model.reload()
        try await wait("never reported") { isDisconnected(model) && !model.isBusy }
        #expect(asked.withLock { $0.isEmpty })
        model.retry()
        try await wait("never failed") { isDisconnected(model) && !model.isBusy }
        #expect(model.phase == .disconnected(message: ServerError.unreachable.localizedDescription, isTrying: false))
        works.withLock { $0 = true }
        model.retry()
        try await wait("never recovered") { model.phase == .loaded }
        #expect(asked.withLock { $0 } == ["smb://geoff@nas/My%20Share", "smb://geoff@nas/My%20Share"])
    }

    @Test func signingInCanTakeAsLongAsItNeedsAndClosingStopsIt() async throws {
        let model = try await loaded(), stopped = Mutex(false)
        model.reconnect = { _ in
            do { try await Task.sleep(for: .seconds(60)) } catch { stopped.withLock { $0 = true }; throw error }
            return []
        }
        server.setMounted(false)
        model.reload()
        try await wait("never reported") { isDisconnected(model) && !model.isBusy }
        model.retry()
        try await Task.sleep(for: .milliseconds(500))
        #expect(isDisconnected(model, trying: true))
        model.stop()
        try await wait("still connecting") { stopped.withLock { $0 } }
    }

    // MARK: Lists

    @Test func expandedFoldersStayWithANoteAndRetryTogether() async throws {
        try server.t.folder("sub"); try server.t.file("sub/x")
        let loader = server.loader(), tree = FolderTree(root: FolderModel(url: server.t.url, loader: loader), expanded: ["sub"], loader: loader)
        func names() -> [String] { tree.rows.map { $0.item?.name ?? "[note]" } }
        tree.start()
        try await wait("not restored") { names() == ["a", "b", "sub", "x"] && !tree.isBusy }
        server.set(.lost)
        tree.reload()
        try await wait("no note") { names() == ["a", "b", "sub", "x", "[note]"] && isDisconnected(tree.root) }
        #expect(tree.expandedFolders == ["sub"])
        server.set(.none)
        tree.retry()
        try await wait("never recovered") { names() == ["a", "b", "sub", "x"] && tree.root.phase == .loaded }
        tree.stop()
    }

    /// Loads take four turns, which stuck folders must not keep.
    @Test func stuckFoldersDoNotHoldUpOthers() async throws {
        let base = try TemporaryFolder()
        for i in 0..<6 { try base.folder("s\(i)"); try base.file("s\(i)/x") }
        try base.folder("z"); try base.file("z/fine")
        let hold = DispatchSemaphore(value: 0), top = base.url.path
        var loader = DirectoryLoader { url in
            if url.lastPathComponent == "x" { _ = hold.wait(timeout: .now() + 20); hold.signal() }
            return try FileItem(url: url)
        }
        loader.patience = .milliseconds(200)
        loader.mounts = { (0..<6).map { .init(path: "\(top)/s\($0)", source: "//nas/s\($0)", isLocal: false, isShown: true) } }
        let tree = FolderTree(root: FolderModel(url: base.url, loader: loader), expanded: (0..<6).map { "s\($0)" } + ["z"], loader: loader)
        // Without watching, only turns can bring news.
        tree.root.start(watching: false)
        try await wait("held up") { tree.rows.contains { $0.item?.name == "fine" } }
        // Refreshing gives them turns again, though they are still stuck. The good
        // folder may go first the first time, but not the second.
        for name in ["new", "newer"] {
            try base.file("z/" + name)
            tree.reload()
            try await wait("held up by refreshing") { tree.rows.contains { $0.item?.name == name } }
        }
        hold.signal()
        try await wait("never recovered") { tree.rows.count { $0.item?.name == "x" } == 6 && !tree.isBusy }
        tree.stop()
    }

    // MARK: The computer

    @Test func serversAreListedWithoutAskingThem() async throws {
        let asked = Mutex<[String]>([])
        var loader = DirectoryLoader { url in
            asked.withLock { $0.append(url.path) }
            return try FileItem(url: url)
        }
        loader.mounts = { [.init(path: "/", source: "/dev/disk1", isLocal: true, isShown: true),
                           .init(path: "/Volumes/FinderpNas", source: "//nas/Share", isLocal: false, isShown: true, capacity: 5000),
                           .init(path: "/Volumes/FinderpHidden", source: "//nas/Other", isLocal: false, isShown: false),
                           .init(path: "/Volumes/A/Inside", source: "//nas/Inside", isLocal: false, isShown: true)] }
        let items = try await loader.loadAll(FolderPath.computer), found = items.filter { $0.name.hasPrefix("Finderp") || $0.name == "Inside" }
        #expect(found.map(\.name) == ["FinderpNas"] && !asked.withLock { $0 }.contains { $0.contains("Finderp") })
        #expect(found.first?.isVolume == true && found.first?.kind == .folder && found.first?.capacity == 5000 && found.first?.isServer == true)
        #expect(items.contains { $0.url.path == "/" && !$0.isServer })
    }

    @Test func aServerIsFoundByPathAlone() {
        let mounts = [("/", true), ("/Volumes/Share", false), ("/private/var/x", false)].map { MountedDisks.Mount(path: $0.0, source: "//nas/x", isLocal: $0.1, isShown: true) }
        #expect(MountedDisks.server(holding: "/Volumes/Share/a/b", in: mounts)?.path == "/Volumes/Share")
        #expect(MountedDisks.server(holding: "/var/x/y", in: mounts)?.path == "/private/var/x")
        #expect(MountedDisks.server(holding: "/Volumes/Share 2", in: mounts) == nil)
        #expect(MountedDisks.server(holding: "/Users", in: mounts) == nil)
    }

    @Test(arguments: [("//geoff@nas/My%20Share", "smb://geoff@nas/My%20Share"), ("https://dav.example/files", "https://dav.example/files"), ("nas:/export", nil), ("/dev/disk4", nil)])
    func aMountKnowsItsAddress(source: String, address: String?) {
        #expect(MountedDisks.Mount(path: "/Volumes/X", source: source, isLocal: false, isShown: true).address?.absoluteString == address)
    }
}

/// What a lost connection does to file operations.
@Suite struct LostConnectionTests {
    @Test func theRestAreNotTriedOneByOne() async throws {
        let b = try Bench(), tried = Mutex(0)
        for name in ["a", "b", "c"] { try b.write(name, name) }
        let queue = FileOperationQueue(trash: TrashCan(move: { _ in tried.withLock { $0 += 1 }; throw POSIXError(.ENOTCONN) }, exists: { _ in true }))
        let result = await queue.run(.trash(["a", "b", "c"].map(b.url)))
        #expect(tried.withLock { $0 } == 1)
        #expect(result.failures.map(\.error) == ["a", "b", "c"].map { .disconnected(name: $0) })
        #expect(b.read("c") == "c")
    }
}
