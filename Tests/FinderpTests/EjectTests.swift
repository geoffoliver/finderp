import AppKit
import Synchronization
import Testing
@testable import Finderp
@testable import FinderpCore

/// Remembers what was ejected, instead of ejecting it.
final class FakeEjector: Sendable {
    let ejected = Mutex<[String]>([])
    func ejector(neighbours: [String: [String]] = [:], error: EjectError? = nil) -> DiskEjector {
        DiskEjector(neighbours: { url in (neighbours[url.lastPathComponent] ?? []).map(EjectTests.disk) }, eject: { url in
            if let error { throw error }
            self.ejected.withLock { $0.append(url.lastPathComponent) }
        })
    }
    var names: [String] { ejected.withLock { $0 } }
}

enum EjectTests { static func disk(_ name: String) -> URL { URL(fileURLWithPath: "/Volumes/\(name)", isDirectory: true) } }

/// Ejecting, with a pretend ejector, except for one disk image made here.
extension WindowTests.FileCommandTests {
    private typealias Folder = FolderWindowController
    private func ejecting(_ ejector: DiskEjector) -> FileCommands {
        let commands = Self.commands(trash: trash, ejector: ejector)
        commands.tell = { [weak self] message, info in self?.told.append(info.isEmpty ? message : "\(message) \(info)") }
        commands.confirm = { message, _, _ in Issue.record("asked: \(message)"); return false }
        return commands
    }
    private func window(_ url: URL, _ mode: ViewMode, _ commands: FileCommands) -> FolderWindowController {
        let state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode)
        let c = FolderWindowController(folder: url, state: state, look: look, preferences: preferences, commands: commands)
        open.append(c)
        c.window?.orderFront(nil)
        return c
    }
    /// A small disk image, mounted in the sample folder.
    private func mount(_ name: String) throws -> URL {
        let url = file(name), image = base.appendingPathComponent(name + ".dmg").path
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try hdiutil("create", "-size", "10m", "-fs", "HFS+", "-volname", name, image)
        try hdiutil("attach", image, "-nobrowse", "-mountpoint", url.path)
        return url
    }
    private func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "hdiutil \(arguments)")
    }

    // MARK: Asking and explaining

    @Test func neighboursAreAskedAboutFirst() async throws {
        let fake = FakeEjector(), commands = ejecting(fake.ejector(neighbours: ["A": ["B"], "B": ["A"]]))
        var asked: [String] = []
        commands.confirm = { message, _, button in asked.append("\(message) \(button)"); return false }
        await commands.eject([EjectTests.disk("A")])
        #expect(asked == ["Ejecting “A” also ejects “B”. Eject All"] && fake.names.isEmpty)
        commands.confirm = { _, _, _ in true }
        await commands.eject([EjectTests.disk("A")])
        #expect(fake.names == ["A"])
        // Both were chosen, so there is nothing to ask, and one goes with the other.
        commands.confirm = { message, _, _ in Issue.record("asked: \(message)"); return false }
        await commands.eject([EjectTests.disk("A"), EjectTests.disk("B")])
        #expect(fake.names == ["A", "A"] && told.isEmpty)
    }

    @Test func aDiskInUseIsExplained() async throws {
        await ejecting(FakeEjector().ejector(error: .inUse(by: "TextEdit"))).eject([EjectTests.disk("A")])
        await ejecting(FakeEjector().ejector(error: .failed("Because."))).eject([EjectTests.disk("A"), EjectTests.disk("B")])
        #expect(told == ["“A” is in use, so it was not ejected. “TextEdit” is using it. Quit it or close its files, then try again.",
                         "“A” could not be ejected. Because.", "“B” could not be ejected. Because."])
    }

    /// These share one disk image, because attaching and detaching them is slow.
    @Test func aRealDisk() async throws {
        let disk = try mount("Stick")
        defer { if MountedDisks.mounts().contains(where: { $0.path.hasSuffix(disk.path) }) { try? hdiutil("detach", disk.path, "-force") } }
        for mode in [ViewMode.icons, .list] { try await checkSelectedDisk(mode) }
        try await checkNotEjectedWhileFilesAreCopied(to: disk)
        try await checkEjectingClosesItsWindowsOnly(disk)
        finish()
    }

    private func checkNotEjectedWhileFilesAreCopied(to disk: URL) async throws {
        let fake = FakeEjector(), commands = ejecting(fake.ejector())
        try Data("old".utf8).write(to: disk.appendingPathComponent("one.txt"))
        // The copy waits here for an answer.
        var answer: CheckedContinuation<ConflictAnswer, Never>?
        commands.ask = { _ in await withCheckedContinuation { answer = $0 } }
        let copy = Task { await commands.run(.copy([file("one.txt")], into: disk)) }
        try await wait("never asked") { answer != nil }
        let mounted = try #require(MountedDisks.mounts().first { $0.path.hasSuffix(disk.path) }).path
        await commands.eject([URL(fileURLWithPath: mounted)])
        #expect(fake.names.isEmpty && told.count == 1 && told[0].contains("still working on files"))
        // Another disk has nothing to do with it.
        await commands.eject([EjectTests.disk("Other")])
        #expect(fake.names == ["Other"])
        answer?.resume(returning: ConflictAnswer(.skip))
        _ = await copy.value
        await commands.eject([URL(fileURLWithPath: mounted)])
        #expect(fake.names == ["Other", "Stick"])
        told = []
    }

    // MARK: Commands

    private func checkSelectedDisk(_ mode: ViewMode) async throws {
        let fake = FakeEjector(), c = window(folder, mode, ejecting(fake.ejector()))
        try await wait("never loaded") { self.status(c) == .items(5) }
        #expect(!isEnabled(#selector(Folder.eject(_:)), c))
        let strip = try #require(find(FolderContainerView.self, in: c.window?.contentView))
        select("one.txt", in: c)
        c.content.onSelectionChange?()
        #expect(!isEnabled(#selector(Folder.eject(_:)), c) && strip.diskNote == nil)
        select("Stick", in: c)
        c.content.onSelectionChange?()
        #expect(isEnabled(#selector(Folder.eject(_:)), c))
        try await wait("no space shown") { strip.diskNote?.hasPrefix("Stick: ") == true && strip.diskNote?.hasSuffix(" available") == true }
        #expect(c.contextMenu(onItems: true).items.map(\.title) == ["Open", "Eject", "Get Info"])
        try await WindowTests.snapshot(c, "disk-\(mode)")
        c.eject(nil)
        try await wait("not ejected") { fake.names == ["Stick"] }
        // Not together with something that is not a disk.
        select("Stick", "one.txt", in: c)
        #expect(!isEnabled(#selector(Folder.eject(_:)), c))
    }

    @Test func theStartupDiskCannotBeEjected() async throws {
        let fake = FakeEjector(), c = window(FolderPath.computer, .list, ejecting(fake.ejector()))
        try await wait("never loaded") { !c.tree.root.items.isEmpty }
        #expect(!isEnabled(#selector(Folder.eject(_:)), c))
        c.content.selectedURLs = [try #require(c.tree.root.items.first { $0.url.path == "/" }).url]
        #expect(!isEnabled(#selector(Folder.eject(_:)), c))
        try await WindowTests.snapshot(c, "computer")
        c.eject(nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.names.isEmpty)
        finish()
    }

    @Test func aDisksOwnWindowEjectsItAndSoDoesTheTrash() async throws {
        let fake = FakeEjector(), commands = ejecting(fake.ejector()), c = window(EjectTests.disk("FinderpNone"), .icons, commands)
        #expect(isEnabled(#selector(Folder.eject(_:)), c))
        c.eject(nil)
        try await wait("not ejected") { fake.names == ["FinderpNone"] }
        c.content.dragBegan([EjectTests.disk("A")])
        c.content.dragEnded(.delete)
        try await wait("not ejected by the Trash") { fake.names == ["FinderpNone", "A"] }
        #expect(told.isEmpty && !commands.isRunning)
        finish()
    }

    // MARK: For real

    private func checkEjectingClosesItsWindowsOnly(_ disk: URL) async throws {
        try FileManager.default.createDirectory(at: disk.appendingPathComponent("Inside"), withIntermediateDirectories: true)
        // Its name begins the same way, but it is not on the disk.
        try FileManager.default.createDirectory(at: file("Stick 2"), withIntermediateDirectories: true)
        let commands = ejecting(.system)
        let app = AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences)
        for url in [folder, disk, disk.appendingPathComponent("Inside"), file("Stick 2")] { app.openFolder(url) }
        try await wait("never opened") { app.windows.count == 4 && app.windows.values.allSatisfy { !$0.tree.isBusy } }
        await commands.eject([disk])
        #expect(told.isEmpty)
        try await wait("windows left open") { Set(app.windows.keys.map { ($0 as NSString).lastPathComponent }) == ["Sample", "Stick 2"] }
        #expect(!MountedDisks.mounts().contains { $0.path.hasSuffix(disk.path) })
        app.windows.values.forEach { $0.window?.close() }
    }
}
