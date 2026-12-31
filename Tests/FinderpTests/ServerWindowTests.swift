import AppKit
import Synchronization
import Testing
@testable import Finderp
@testable import FinderpCore

/// Remembers what it was asked to connect to. Waits until told what happened.
private final class FakeConnector: Sendable {
    struct State {
        var asked: [String] = []
        var cancelled = 0
        var waiting: CheckedContinuation<[URL], any Error>?
    }
    let state = Mutex(State())
    var asked: [String] { state.withLock { $0.asked } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    var connector: ServerConnector {
        ServerConnector { url in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { done in
                    self.state.withLock { $0.asked.append(url.absoluteString); $0.waiting = done }
                }
            } onCancel: {
                self.state.withLock { $0.cancelled += 1 }
                self.answer(.failure(CancellationError()))
            }
        }
    }
    func answer(_ result: Result<[URL], any Error>) {
        state.withLock { state in defer { state.waiting = nil }; return state.waiting }?.resume(with: result)
    }
}

private final class FakeBrowser: Sendable {
    let continuations = Mutex<[AsyncStream<NearbyServers>.Continuation]>([])
    let ended = Mutex(0)
    var browser: ServerBrowser {
        ServerBrowser {
            let (stream, continuation) = AsyncStream<NearbyServers>.makeStream()
            continuation.onTermination = { _ in self.ended.withLock { $0 += 1 } }
            self.continuations.withLock { $0.append(continuation) }
            return stream
        }
    }
    var started: Int { continuations.withLock { $0.count } }
    func send(_ servers: NearbyServers) { continuations.withLock { $0.last }?.yield(servers) }
}

extension WindowTests { @MainActor @Suite(.serialized) final class ServerWindowTests {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    private let fake = FakeConnector(), nearby = FakeBrowser()
    var opened: [String] = []

    init() { _ = NSApplication.shared }

    private func make() -> ServerWindowController {
        let c = ServerWindowController(connector: fake.connector, browser: nearby.browser, preferences: preferences) { [weak self] in self?.opened += $0.map(\.path) }
        c.showWindow(nil)
        return c
    }
    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }
    private func titles(_ c: ServerWindowController) -> [String] { c.rows.map(\.title) }

    @Test func connectingOpensWhatWasMountedAndRemembersTheServer() async throws {
        let c = make()
        c.field.stringValue = "geoff:secret@nas/a"
        c.connect(nil)
        try await wait("not asked") { self.fake.asked == ["smb://geoff:secret@nas/a"] }
        #expect(c.isConnecting && !c.field.isEnabled && c.message.stringValue == "Connecting to “nas”…")
        c.connect(nil)
        #expect(preferences.recentServers.isEmpty)
        fake.answer(.success([URL(fileURLWithPath: "/Volumes/a"), URL(fileURLWithPath: "/Volumes/b")]))
        try await wait("still open") { c.window?.isVisible == false }
        #expect(opened == ["/Volumes/a", "/Volumes/b"] && fake.asked.count == 1)
        #expect(preferences.recentServers == ["smb://geoff@nas/a"])
        // The password is gone from the field as well.
        c.showWindow(nil)
        #expect(c.field.stringValue == "smb://geoff@nas/a" && titles(c).contains("smb://geoff@nas/a"))
        c.window?.close()
    }

    @Test func failuresAreShownAndNothingIsRemembered() async throws {
        let c = make()
        defer { c.window?.close() }
        c.connect(nil)
        #expect(c.message.stringValue == "Type the address of a server." && !c.isConnecting)
        c.field.stringValue = "nas"
        c.connect(nil)
        try await wait("not asked") { self.fake.asked.count == 1 }
        fake.answer(.failure(ServerError.unreachable))
        try await wait("still connecting") { !c.isConnecting }
        #expect(c.message.stringValue == ServerError.unreachable.errorDescription && c.field.stringValue == "nas" && c.field.isEnabled)
        #expect(c.window?.isVisible == true && opened.isEmpty && preferences.recentServers.isEmpty)
    }

    @Test func cancellingTheSignInSaysNothing() async throws {
        let c = make()
        defer { c.window?.close() }
        c.field.stringValue = "nas"
        c.connect(nil)
        try await wait("not asked") { self.fake.asked.count == 1 }
        fake.answer(.failure(CancellationError()))
        try await wait("still connecting") { !c.isConnecting }
        #expect(c.message.stringValue.isEmpty && c.window?.isVisible == true && opened.isEmpty)
    }

    @Test func closingTheWindowStopsConnecting() async throws {
        let c = make()
        c.field.stringValue = "nas"
        c.connect(nil)
        try await wait("not asked") { self.fake.asked.count == 1 }
        c.window?.close()
        try await wait("not cancelled") { self.fake.cancelled == 1 }
        c.showWindow(nil)
        #expect(!c.isConnecting && c.field.isEnabled && c.message.stringValue.isEmpty)
        // The first request ending must not disturb the second.
        c.connect(nil)
        try await wait("not asked again") { self.fake.asked.count == 2 }
        #expect(c.isConnecting && opened.isEmpty)
        fake.answer(.success([URL(fileURLWithPath: "/Volumes/a")]))
        try await wait("not opened") { self.opened == ["/Volumes/a"] }
    }

    @Test func nearbyServersAreListedOnlyWhileOpen() async throws {
        preferences.rememberServer("smb://old")
        let c = make()
        #expect(titles(c) == ["Recent Servers", "smb://old", "Nearby", "Looking for servers…"])
        try await wait("not looking") { self.nearby.started == 1 }
        nearby.send(.found([NearbyServer(name: "Zed", domain: "local."), NearbyServer(name: "attic", domain: "local.")]))
        try await wait("not listed") { self.titles(c) == ["Recent Servers", "smb://old", "Nearby", "attic", "Zed"] }
        c.table.selectRowIndexes([4], byExtendingSelection: false)
        try await WindowTests.snapshot(c, "connect-to-server")
        #expect(c.field.stringValue == "smb://Zed._smb._tcp.local")
        // The choice survives a change in the list.
        nearby.send(.found([NearbyServer(name: "Zed", domain: "local.")]))
        try await wait("not removed") { self.titles(c).count == 4 }
        #expect(c.table.selectedRow == 3 && c.field.stringValue == "smb://Zed._smb._tcp.local")
        nearby.send(.notAllowed)
        try await wait("not explained") { self.titles(c).last?.contains("Local Network") == true }
        c.window?.close()
        try await wait("still looking") { self.nearby.ended.withLock { $0 } == 1 }
        c.showWindow(nil)
        try await wait("not looking again") { self.nearby.started == 2 }
        c.window?.close()
    }

    @Test func onlyServersCanBeChosen() throws {
        preferences.rememberServer("smb://old")
        let c = make()
        defer { c.window?.close() }
        #expect((0..<4).map { c.tableView(c.table, shouldSelectRow: $0) } == [false, true, false, false])
    }

    @Test func recentServersCanBeForgotten() throws {
        for name in 0..<12 { preferences.rememberServer("smb://s\(name)") }
        preferences.rememberServer("smb://S5")
        #expect(preferences.recentServers == ["smb://S5", "smb://s11", "smb://s10", "smb://s9", "smb://s8", "smb://s7", "smb://s6", "smb://s4", "smb://s3", "smb://s2"])
        let c = make()
        defer { c.window?.close() }
        c.table.selectRowIndexes([1], byExtendingSelection: false)
        c.forget(nil)
        #expect(preferences.recentServers.first == "smb://s11" && c.rows[1].title == "smb://s11")
    }

    @Test func theCommandIsInTheGoMenu() throws {
        let menu = try #require(MainMenu.build().items.first { $0.title == "Go" }?.submenu)
        let item = try #require(menu.items.first { $0.title == "Connect to Server…" })
        #expect(item.action == #selector(AppDelegate.connectToServer(_:)) && item.keyEquivalent == "k" && item.keyEquivalentModifierMask == .command)
    }
} }
