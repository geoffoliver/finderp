import AppKit
import Synchronization
import Testing
@testable import Finderp
@testable import FinderpCore

/// Windows on a pretend server, which is the sample folder.
extension WindowTests.FileCommandTests {
    private typealias Folder = FolderWindowController
    private final class Server: Sendable {
        let isMounted = Mutex(true)
        let path: String
        init(_ url: URL) { path = url.path }
        var loader: DirectoryLoader {
            var loader = DirectoryLoader()
            loader.mounts = { self.isMounted.withLock { $0 } ? [.init(path: self.path, source: "//nas/Sample", isLocal: false, isShown: true)] : [] }
            return loader
        }
        func set(_ mounted: Bool) { isMounted.withLock { $0 = mounted } }
    }
    private func isDisconnected(_ c: FolderWindowController, trying: Bool = false) -> Bool {
        if case .disconnected(_, trying) = status(c) { true } else { false }
    }
    private func app(_ server: Server, connector: ServerConnector = .none, ejector: DiskEjector = .none) -> AppDelegate {
        let commands = Self.commands(trash: trash, ejector: ejector)
        commands.tell = { [weak self] message, _ in self?.told.append(message) }
        return AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences,
                           connector: connector, loader: server.loader)
    }
    private func post(_ name: Notification.Name, _ url: URL) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared, userInfo: [NSWorkspace.volumeURLUserInfoKey: url])
    }

    @Test(arguments: [ViewMode.icons, .list]) func aDisconnectedWindowSaysSoAndTurnsCommandsOff(mode: ViewMode) async throws {
        let server = Server(folder), state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands, loader: server.loader)
        open.append(c)
        c.window?.orderFront(nil)
        try await wait("never loaded") { self.status(c) == .items(4) && !c.tree.isBusy }
        select("one.txt", in: c)
        c.content.beginRenaming(file("one.txt"), typed: "typed")
        server.set(false)
        c.refresh(nil)
        try await wait("never disconnected") { self.isDisconnected(c) && !c.tree.isBusy }
        // What was selected is out of sight, so nothing may happen to it.
        #expect(editor(c) == nil && c.content.view.isHidden)
        for action in [#selector(Folder.moveToTrash(_:)), #selector(Folder.copy(_:)), #selector(Folder.renameSelection(_:)), #selector(Folder.openSelection(_:)),
                       #selector(Folder.quickLook(_:)), #selector(Folder.getInfo(_:)), #selector(Folder.newFolder(_:))] {
            #expect(!isEnabled(action, c), "\(action)")
        }
        c.moveToTrash(nil)
        try await WindowTests.snapshot(c, "disconnected-\(mode)")
        server.set(true)
        let button = try #require(find(FolderContainerView.self, in: c.window?.contentView)).retryButton
        #expect(button.isEnabled && button.title == "Try Again")
        button.performClickAction()
        try await wait("never recovered") { self.status(c) == .items(4) }
        #expect(selected(c) == ["one.txt"] && !c.content.view.isHidden && isEnabled(#selector(Folder.moveToTrash(_:)), c))
        #expect(c.window?.firstResponder === c.content.focusView)
        #expect(try disk().contains("one.txt") && told.isEmpty)
        finish()
    }

    @Test func aServersWindowHasItsOwnIconEvenWhenItIsLost() async throws {
        let server = Server(folder), state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: .icons)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands, loader: server.loader)
        open.append(c)
        #expect(c.titleIconKind(of: folder) == .server && c.titleIconKind(of: file("Alpha")) == .folder)
        #expect(c.titleIconKind(of: URL(fileURLWithPath: "/")) == .disk && c.titleIconKind(of: FolderPath.computer) == .computer)
        try await wait("never loaded") { self.status(c) == .items(4) }
        server.set(false)
        c.refresh(nil)
        try await wait("never disconnected") { self.isDisconnected(c) }
        #expect(c.titleIconKind(of: folder) == .server)
        finish()
    }

    @Test func aServerDroppedByMacOSKeepsItsWindowsAndRetryConnectsAgain() async throws {
        let server = Server(folder), asked = Mutex<[String]>([]), top = folder
        let app = app(server, connector: ServerConnector { url in
            asked.withLock { $0.append(url.absoluteString) }
            server.set(true)
            return [top]
        })
        for url in [folder, file("Alpha")] { app.openFolder(url) }
        try await wait("never opened") { app.windows.count == 2 && app.windows.values.allSatisfy { $0.tree.root.phase == .loaded && !$0.tree.isBusy } }
        server.set(false)
        post(NSWorkspace.didUnmountNotification, folder)
        try await wait("never disconnected") { app.windows.count == 2 && app.windows.values.allSatisfy { self.isDisconnected($0) && !$0.tree.isBusy } }
        #expect(asked.withLock { $0.isEmpty })
        let first = try #require(app.windows[folder.path])
        try #require(find(FolderContainerView.self, in: first.window?.contentView)).onRetry?()
        try await wait("never recovered") { self.status(first) == .items(4) }
        #expect(asked.withLock { $0 } == ["smb://nas/Sample"])
        // The other window hears of it too.
        post(NSWorkspace.didMountNotification, folder)
        try await wait("other never recovered") { app.windows.values.allSatisfy { $0.tree.root.phase == .loaded } }
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func ejectingAServerStillClosesItsWindows() async throws {
        let server = Server(folder), fake = FakeEjector(), commands = Self.commands(trash: trash, ejector: fake.ejector())
        let app = AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences, loader: server.loader)
        app.openFolder(folder)
        try await wait("never opened") { app.windows.values.first?.tree.root.phase == .loaded }
        await commands.eject([folder])
        #expect(fake.names == ["Sample"])
        server.set(false)
        post(NSWorkspace.didUnmountNotification, folder)
        try await wait("left open") { app.windows.isEmpty }
    }

    @Test func aFailedEjectIsNotTakenForOneLater() async throws {
        let commands = Self.commands(trash: trash, ejector: FakeEjector().ejector(error: .failed("Because.")))
        commands.tell = { _, _ in }
        await commands.eject([folder])
        #expect(!commands.wasEjected(folder))
    }

    /// Otherwise a lost server would keep Finderp from ever quitting.
    @Test func quittingAsksWhenSomethingWillNotStop() async throws {
        var asked: [String] = []
        let isQuitting = Mutex(true)
        commands.confirm = { message, _, button in asked.append("\(message) \(button)"); return isQuitting.withLock { $0 } }
        #expect(await commands.finish(patience: .milliseconds(100)))
        let stuck = DispatchSemaphore(value: 0)
        let slow = FileCommands(queue: FileOperationQueue(trash: TrashCan(move: { _ in _ = stuck.wait(timeout: .now() + 20); throw POSIXError(.ENXIO) }, exists: { _ in true })),
                                trash: commands.trash)
        slow.tell = { _, _ in }
        slow.confirm = commands.confirm
        let job = Task { await slow.run(.trash([file("one.txt")])) }
        try await wait("never began") { slow.isRunning }
        #expect(await slow.finish(patience: .milliseconds(100)))
        isQuitting.withLock { $0 = false }
        #expect(await !slow.finish(patience: .milliseconds(100)))
        #expect(asked == Array(repeating: "Finderp is waiting for a disk or server that is not answering. Quit Anyway", count: 2))
        stuck.signal()
        _ = await job.value
        #expect(await slow.finish(patience: .seconds(5)))
        #expect(asked.count == 2)
    }
}

private extension NSButton {
    /// `performClick` would end the tests' run loop.
    func performClickAction() { _ = target?.perform(action, with: self) }
}
