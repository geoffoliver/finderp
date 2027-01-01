import AppKit
import FinderpCore
import Testing
@testable import Finderp

/// Downloads can update themselves. Copies people build themselves cannot.
extension WindowTests { @MainActor @Suite final class UpdatesTests {
    private var isAutomatic = false, checks = 0
    private var updates: Updates { Updates(isAutomatic: { self.isAutomatic }, setAutomatic: { self.isAutomatic = $0 }, check: { self.checks += 1 }) }
    private var preferences: Preferences { Preferences(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!) }

    init() { _ = NSApplication.shared }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.first?.submenu?.items.map(\.title) ?? [] }

    @Test func theCommandIsOnlyInDownloads() {
        #expect(titles(MainMenu.build(canUpdate: true)).prefix(2) == ["About Finderp", "Check for Updates…"])
        #expect(!titles(MainMenu.build()).contains("Check for Updates…"))
        let app = AppDelegate(store: WindowStateStore(file: FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID()).json")),
                              preferences: preferences, updates: updates)
        app.checkForUpdates(nil)
        #expect(checks == 1)
    }

    @Test func settingsTurnsAutomaticChecksOnAndOff() {
        let pane = GeneralSettings(preferences, updates: updates)
        _ = pane.view
        #expect(pane.checksForUpdates.superview != nil && pane.checksForUpdates.state == .off)
        pane.checksForUpdates.performClick(nil)
        #expect(isAutomatic)
        // Sparkle's own question can change it too.
        isAutomatic = false
        pane.viewWillAppear()
        #expect(pane.checksForUpdates.state == .off)
    }

    @Test func settingsSaysNothingWithoutUpdates() {
        let pane = GeneralSettings(preferences)
        _ = pane.view
        #expect(pane.checksForUpdates.superview == nil)
    }

    @Test func onlyAnAddressAndAKeyMakeUpdatesPossible() {
        #expect(Updates.isPossible(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "abc"]))
        #expect(!Updates.isPossible(["SUFeedURL": "https://example.com/appcast.xml"]))
        #expect(!Updates.isPossible(["SUPublicEDKey": "abc"]) && !Updates.isPossible([:]))
        // The tests are not a download either.
        #expect(Updates.system() == nil)
    }
} }
