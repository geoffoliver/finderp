import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// The `finderp` command: its script, its link, and what the app does when handed paths.
extension WindowTests.FileCommandTests {
    private var alpha: URL { folder.appendingPathComponent("Alpha") }
    private func close(_ app: AppDelegate) { app.windows.values.forEach { $0.window?.close() } }
    private func came(_ url: URL, _ app: AppDelegate) async throws -> FolderWindowController {
        try await wait("never opened \(url.lastPathComponent)") { app.windows[url.path]?.tree.root.phase == .loaded && app.windows[url.path]?.window?.isVisible == true }
        return try #require(app.windows[url.path])
    }

    // MARK: The app

    @Test func handedFoldersOpenAndFilesAreShown() async throws {
        let app = app()
        preferences.openFolders = [folder.path]
        app.restoreWindows()
        let c = try await came(folder, app)
        try await Task.sleep(for: .milliseconds(100))
        app.application(NSApp, open: [alpha, folder.appendingPathComponent("one.txt"), folder.appendingPathComponent("two.txt")])
        _ = try await came(alpha, app)
        try await wait("not selected") { self.selected(c) == ["one.txt", "two.txt"] }
        #expect(app.windows.count == 2)
        close(app)
    }

    @Test func aFileOpensItsFolderWithEveryOneSelected() async throws {
        let app = app()
        preferences.openFolders = [alpha.path]
        app.restoreWindows()
        _ = try await came(alpha, app)
        try await Task.sleep(for: .milliseconds(100))
        app.application(NSApp, open: [folder.appendingPathComponent("one.txt"), folder.appendingPathComponent("two.txt")])
        let c = try await came(folder, app)
        try await wait("not selected") { self.selected(c) == ["one.txt", "two.txt"] }
        close(app)
    }

    @Test func foldersHandedAtTheStartOpenInFront() async throws {
        let app = app()
        preferences.openFolders = [folder.path]
        app.application(NSApp, open: [alpha])
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.windows.isEmpty)
        app.restoreWindows()
        _ = try await came(folder, app)
        let front = try await came(alpha, app)
        try await wait("not in front") { NSApp.orderedWindows.first { $0.windowController is FolderWindowController } === front.window }
        close(app)
    }

    @Test func aFolderHandedAtTheStartIsTheOnlyNewWindow() async throws {
        let app = app()
        preferences.openFolders = []
        preferences.newWindowFolder = folder
        app.application(NSApp, open: [alpha])
        app.restoreWindows()
        _ = try await came(alpha, app)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.keys.sorted() == [alpha.path])
        close(app)
    }

    // MARK: The script

    /// Runs a copy of the script, through a link, that lists what it would have opened.
    private func run(_ arguments: String...) throws -> (opened: [String], said: String, status: Int32) {
        let bin = base.appendingPathComponent("My App.app/Contents/Resources/bin"), files = FileManager.default
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/finderp").standardizedFileURL
        let text = try String(contentsOf: source, encoding: .utf8), script = bin.appendingPathComponent("finderp"), link = base.appendingPathComponent("finderp")
        #expect(text.contains("\n/usr/bin/open "))
        try text.replacingOccurrences(of: "/usr/bin/open ", with: "printf '%s\\n' ").write(to: script, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try? files.removeItem(at: link)
        try files.createSymbolicLink(at: link, withDestinationURL: script)
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = link
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let opened = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let said = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // The shell gives the temporary folder's other name.
        return (opened.split(separator: "\n").map { $0.hasPrefix("/private/var/") ? String($0.dropFirst(8)) : String($0) }, said, process.terminationStatus)
    }
    private var handedOver: [String] { ["-a", base.appendingPathComponent("My App.app").path] }

    @Test func theCommandAloneOpensTheCurrentFolder() throws {
        let result = try run()
        #expect(result.opened == handedOver + [folder.path + "/."] && result.said.isEmpty && result.status == 0)
    }

    @Test func theCommandTakesAnyName() throws {
        for name in ["-a", "two words", "it's $HOME"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        let result = try run("-a", "two words", "it's $HOME", alpha.path, "..")
        #expect(result.opened == handedOver + ["-a", "two words", "it's $HOME", "Alpha", ".."].map { folder.path + "/" + $0 })
        #expect(result.said.isEmpty && result.status == 0)
    }

    @Test func theCommandSaysWhatIsNotThere() throws {
        let some = try run("nope", "Alpha", "")
        #expect(some.opened == handedOver + [alpha.path] && some.status == 1)
        #expect(some.said == "finderp: There is nothing at “nope”.\nfinderp: There is nothing at “”.\n")
        let none = try run("nope")
        #expect(none.opened.isEmpty && none.status == 1)
    }

    // MARK: The link

    /// A command whose link goes in a folder of its own.
    private func command(_ app: String = "Finderp.app", asAdministrator: @escaping (String) throws -> Bool = { _ in Issue.record("asked for a password"); return false }) throws -> TerminalCommand {
        let script = base.appendingPathComponent(app + "/Contents/Resources/bin/finderp"), bin = base.appendingPathComponent("it's bin")
        for folder in [script.deletingLastPathComponent(), bin] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return TerminalCommand(link: bin.appendingPathComponent("finderp"), script: script, asAdministrator: asAdministrator)
    }
    private func end(_ command: TerminalCommand) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: command.link.path) }
    private func sh(_ text: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", text]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    @Test func theLinkIsMadeAndFollowsTheApp() throws {
        let first = try command(), moved = try command("Apps/Finderp.app")
        #expect(first.state == .missing)
        try first.install()
        #expect(first.state == .installed && end(first) == first.script.path)
        #expect(moved.state == .elsewhere(first.script.path))
        try moved.install()
        #expect(moved.state == .installed)
    }

    @Test(arguments: [false, true]) func somethingElseWithTheNameIsLeftAlone(isLink: Bool) throws {
        let command = try command()
        if isLink { try FileManager.default.createSymbolicLink(atPath: command.link.path, withDestinationPath: "/usr/bin/true") } else { try Data("mine".utf8).write(to: command.link) }
        #expect(command.state == .taken)
        #expect(throws: TerminalCommand.Problem.self) { try command.install() }
        #expect(isLink ? end(command) == "/usr/bin/true" : try Data(contentsOf: command.link) == Data("mine".utf8))
    }

    @Test func aPasswordIsAskedForOnlyIfNeeded() throws {
        var asked = 0
        /// Stands for the administrator, who may write there.
        let bin = base.appendingPathComponent("it's bin").path
        func allow(_ yes: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: yes ? 0o755 : 0o555], ofItemAtPath: bin) }
        let first = try command { text in
            asked += 1
            try allow(true)
            defer { try? allow(false) }
            return try self.sh(text)
        }
        defer { try? allow(true) }
        try allow(false)
        try first.install()
        #expect(asked == 1 && first.state == .installed)
        // Also replaces a link to another copy.
        try allow(true)
        let moved = try command("Apps/Finderp.app", asAdministrator: first.asAdministrator)
        try allow(false)
        try moved.install()
        #expect(asked == 2 && moved.state == .installed)
    }

    @Test func somethingThatAppearsDuringThePasswordIsLeftAlone() throws {
        let bin = base.appendingPathComponent("it's bin").path
        func allow(_ yes: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: yes ? 0o755 : 0o555], ofItemAtPath: bin) }
        let link = URL(fileURLWithPath: bin).appendingPathComponent("finderp")
        let command = try command { text in
            try allow(true)
            try Data("mine".utf8).write(to: link)
            return try self.sh(text)
        }
        try allow(false)
        defer { try? allow(true) }
        try? command.install()
        #expect(try Data(contentsOf: link) == Data("mine".utf8))
    }

    @Test func cancellingThePasswordSaysNothing() throws {
        let command = try command { _ in false }, bin = command.link.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bin)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin) }
        try command.install()
        #expect(command.state == .missing)
    }

    @Test func aDownloadThatWasNotMovedIsRefused() throws {
        let command = try command("AppTranslocation/Finderp.app")
        #expect(throws: TerminalCommand.Problem.self) { try command.install() }
        #expect(command.state == .missing)
    }

    @Test func settingsInstallsTheCommand() async throws {
        let command = try command(), pane = GeneralSettings(preferences, command: command)
        pane.explain = { message, _ in Issue.record("said: \(message)") }
        _ = pane.view
        #expect(pane.commandState.stringValue == "Not installed" && pane.commandButton.isEnabled)
        try await WindowTests.snapshot(NSWindowController(window: NSWindow(contentViewController: pane)), "terminal-command")
        pane.commandButton.performClick(nil)
        #expect(command.state == .installed && pane.commandButton.title == "Installed" && !pane.commandButton.isEnabled)
    }
}
