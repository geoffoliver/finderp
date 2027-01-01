import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// Asking for Full Disk Access before any folder is read.
extension WindowTests.FileCommandTests {
    @MainActor final class FakeAccess {
        var isOn = false, opened = 0
        var access: DiskAccess { DiskAccess(isOn: { self.isOn }, openSettings: { self.opened += 1 }) }
    }
    private func app(_ fake: FakeAccess) -> AppDelegate {
        AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences, diskAccess: fake.access)
    }
    private func finish(_ app: AppDelegate) {
        app.windows.values.forEach { $0.window?.close() }
        #expect(app.accessRequest == nil)
    }
    private func came(_ app: AppDelegate) async throws { try await wait("never opened") { app.windows[self.folder.path]?.window?.isVisible == true } }

    @Test func accessIsAskedForBeforeAnyFolderOpens() async throws {
        let fake = FakeAccess(), app = app(fake)
        preferences.openFolders = [folder.path]
        app.start()
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.isEmpty && app.accessRequest?.window?.isVisible == true)
        if let request = app.accessRequest { try await WindowTests.snapshot(request, "disk-access") }
        // macOS quits the app to turn access on, which must not lose the list.
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        #expect(preferences.openFolders == [folder.path])
        app.accessRequest?.decline(nil)
        finish(app)
    }

    @Test func openingSettingsWaitsAndCarriesOnOnceAccessIsOn() async throws {
        let fake = FakeAccess(), app = app(fake)
        preferences.openFolders = [folder.path]
        app.start()
        app.accessRequest?.openSettings(nil)
        #expect(fake.opened == 1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.isEmpty && app.accessRequest?.window?.isVisible == true)
        fake.isOn = true
        try await came(app)
        #expect(!preferences.declinedDiskAccess)
        finish(app)
    }

    @Test(arguments: [false, true]) func notNowCarriesOnAndIsRemembered(byClosing: Bool) async throws {
        let fake = FakeAccess(), first = app(fake)
        preferences.openFolders = [folder.path]
        first.start()
        let request = try #require(first.accessRequest)
        if byClosing { request.window?.performClose(nil) } else { request.decline(nil) }
        try await came(first)
        #expect(preferences.declinedDiskAccess && request.window?.isVisible == false && fake.opened == 0)
        finish(first)
        preferences.openFolders = [folder.path]
        let second = app(fake)
        second.start()
        #expect(second.accessRequest == nil)
        try await came(second)
        finish(second)
    }

    @Test func nothingIsAskedWithAccess() async throws {
        let fake = FakeAccess(), app = app(fake)
        fake.isOn = true
        preferences.openFolders = [folder.path]
        app.start()
        #expect(app.accessRequest == nil)
        try await came(app)
        finish(app)
    }

    @Test func aFolderOpenedWhileAskingIsKept() async throws {
        let fake = FakeAccess(), app = app(fake), alpha = folder.appendingPathComponent("Alpha")
        preferences.openFolders = [folder.path]
        app.start()
        app.openFolder(alpha)
        try await wait("never opened") { app.windows[alpha.path]?.window?.isVisible == true }
        #expect(preferences.openFolders == [folder.path])
        app.accessRequest?.decline(nil)
        try await came(app)
        try await wait("not listed") { Set(self.preferences.openFolders) == [self.folder.path, alpha.path] }
        finish(app)
    }

    @Test func settingsShowsWhetherAccessIsOn() {
        let fake = FakeAccess(), pane = GeneralSettings(preferences, diskAccess: fake.access)
        _ = pane.view
        #expect(pane.accessState.stringValue == "Off")
        pane.accessButton.performClick(nil)
        #expect(fake.opened == 1)
        fake.isOn = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(pane.accessState.stringValue == "On")
    }

    @Test func anUnreadableFileMeansNoAccess() throws {
        let file = base.appendingPathComponent("guarded")
        #expect(DiskAccess.canRead(file.path), "a missing file says nothing, so nobody is asked")
        try Data([1]).write(to: file)
        #expect(DiskAccess.canRead(file.path))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(!DiskAccess.canRead(file.path))
    }
}
