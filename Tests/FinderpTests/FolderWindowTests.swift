import AppKit
import Testing
@testable import Finderp
import FinderpCore
import FinderpSkin

/// Uses real windows on temporary folders. Set FINDERP_SNAPSHOTS to a folder
/// to also save pictures of them.
@MainActor @Suite(.serialized) final class FolderWindowTests {
    let folder: URL
    let look = SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    let preferences = Preferences(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    var open: [FolderWindowController] = []

    init() throws {
        _ = NSApplication.shared
        if NSApp.windowsMenu == nil { NSApp.mainMenu = MainMenu.build() }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)/Sample Folder").resolvingSymlinksInPath()
        for name in ["Projects", "Letters", "System Folder"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["Read Me.txt", "Budget 2026.csv", "A document with quite a long name that needs two lines.rtf", "photo.png"] {
            try Data(count: 2000).write(to: folder.appendingPathComponent(name))
        }
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Letters alias"), withDestinationURL: folder.appendingPathComponent("Letters"))
    }

    deinit { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }

    func show(_ url: URL, _ mode: ViewMode, size: CGSize = CGSize(width: 520, height: 320), count: Int? = nil) async throws -> FolderWindowController {
        let state = FolderViewState(frame: CGRect(origin: CGPoint(x: 120, y: 200), size: size), viewMode: mode)
        let c = FolderWindowController(folder: url, state: state, look: look, preferences: preferences)
        open.append(c)
        c.window?.orderFront(nil)
        if let count { try await wait("folder never loaded") { self.status(c) == .items(count) } }
        return c
    }

    func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }
    func status(_ c: FolderWindowController) -> FolderContainerView.Status? { find(FolderContainerView.self, in: c.window?.contentView)?.status }

    func snapshot(_ c: NSWindowController, _ name: String) async throws {
        guard let out = ProcessInfo.processInfo.environment["FINDERP_SNAPSHOTS"], let view = c.window?.contentView else { return }
        // Lets icons arrive.
        try await Task.sleep(for: .milliseconds(700))
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
    }

    func finish() { open.forEach { $0.window?.close() } }

    func key(_ text: String, code: UInt16 = 0, _ c: FolderWindowController) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: c.window!.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    @Test func aFileAddedElsewhereAppears() async throws {
        let c = try await show(folder, .icons, count: 8)
        try await Task.sleep(for: .milliseconds(300))
        try Data().write(to: folder.appendingPathComponent("new"))
        try await wait("new file never appeared") { self.status(c) == .items(9) }
        finish()
    }

    @Test func switchingViewsKeepsTheSelection() async throws {
        let c = try await show(folder, .icons, count: 8)
        let icons = try #require(find(IconCollectionView.self, in: c.window?.contentView))
        icons.keyDown(with: try key("b", c))
        #expect(icons.selectionIndexPaths.count == 1)
        try await snapshot(c, "icons")
        c.viewAsList(nil)
        let table = try #require(find(NSTableView.self, in: c.window?.contentView))
        #expect(table.numberOfRows == 8)
        #expect(table.selectedRowIndexes == IndexSet(integer: 1))
        try await snapshot(c, "list")
        finish()
    }

    @Test func arrowKeysMoveTheSelection() async throws {
        let c = try await show(folder, .icons, count: 8)
        let icons = try #require(find(IconCollectionView.self, in: c.window?.contentView))
        c.window?.makeFirstResponder(icons)
        icons.keyDown(with: try key("a", c))
        icons.keyDown(with: try key("\u{F703}", code: 124, c))
        #expect(icons.selectionIndexPaths == [IndexPath(item: 1, section: 0)])
        icons.selectAll(nil)
        #expect(icons.selectionIndexPaths.count == 8)
        finish()
    }

    @Test func openingUsesTheSelectedItems() async throws {
        let c = try await show(folder, .icons, count: 8)
        var opened: [String] = []
        c.onOpen = { opened = $0.map(\.name) }
        try #require(find(IconCollectionView.self, in: c.window?.contentView)).keyDown(with: try key("p", c))
        c.openSelection(nil)
        #expect(opened == ["photo.png"])
        finish()
    }

    @Test func sortingFromTheListHeaderIsSaved() async throws {
        let c = try await show(folder, .list, count: 8)
        var saved: FolderViewState?
        c.onStateChange = { saved = $0 }
        let table = try #require(find(NSTableView.self, in: c.window?.contentView))
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: false)]
        #expect(saved?.sort == FolderSort(key: .name, ascending: false))
        finish()
    }

    @Test func shadedWindowsRememberTheirFullSize() async throws {
        let c = try await show(folder, .icons, count: 8)
        var saved: FolderViewState?
        c.onStateChange = { saved = $0 }
        let window = try #require(c.window as? ClassicWindow), full = window.frame
        window.setShaded(true)
        #expect(saved?.isShaded == true)
        #expect(saved?.frame == full)
        try await snapshot(c, "shaded")
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func scrollBarsLeaveRoomForTheGrowBox(mode: ViewMode) async throws {
        let c = try await show(folder, mode, count: 8)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(find(SkinnedScrollView.self, in: c.window?.contentView))
        let vertical = try #require(scroll.verticalScroller), horizontal = try #require(scroll.horizontalScroller)
        #expect(scroll.hasHorizontalScroller && !horizontal.isHidden)
        #expect(vertical.frame.maxY <= horizontal.frame.minY)
        #expect(horizontal.frame.maxX <= vertical.frame.minX)
        finish()
    }

    @Test func onlyAliasesToFoldersAreFolderAliases() throws {
        let file = folder.appendingPathComponent("File alias"), broken = folder.appendingPathComponent("Broken alias")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folder.appendingPathComponent("photo.png"))
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: folder.appendingPathComponent("nothing"))
        #expect(ItemOpener.leadsToFolder(folder.appendingPathComponent("Letters alias")))
        #expect(!ItemOpener.leadsToFolder(file))
        #expect(!ItemOpener.leadsToFolder(broken))
    }

    @Test func pathMenuLeadsUpToTheDisk() async throws {
        let c = try await show(folder, .icons, count: 8)
        var opened: URL?
        c.onOpenFolder = { opened = $0 }
        let menu = c.pathMenu()
        #expect(menu.items.first?.title == "Sample Folder")
        #expect(menu.items.last?.title == FileManager.default.displayName(atPath: "/"))
        #expect(menu.items.allSatisfy { $0.image != nil })
        menu.performActionForItem(at: 1)
        #expect(opened?.path == folder.deletingLastPathComponent().path)
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func iconsKnowWhereTheyAreOnScreen(mode: ViewMode) async throws {
        let c = try await show(folder, mode, count: 8)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let icon = try #require(c.iconFrame(for: folder.appendingPathComponent("Letters")))
        #expect(try #require(c.window).frame.contains(icon))
        #expect(c.iconFrame(for: folder.appendingPathComponent("nothing")) == nil)
        (c.window as? ClassicWindow)?.setShaded(true)
        #expect(c.iconFrame(for: folder.appendingPathComponent("Letters")) == nil)
        finish()
    }

    @Test func columnsFollowThePreferences() async throws {
        let c = try await show(folder, .list, count: 8)
        let table = try #require(find(NSTableView.self, in: c.window?.contentView))
        func shown() -> [String] { table.tableColumns.filter { !$0.isHidden }.map(\.title) }
        #expect(shown() == ["Name", "Date Modified", "Size", "Kind"])
        preferences.columns = [.created]
        #expect(shown() == ["Name", "Date Created"])
        finish()
    }

    @Test func missingFolderExplainsItself() async throws {
        let c = try await show(folder.appendingPathComponent("Gone"), .icons)
        try await wait("no error shown") { if case .failed = self.status(c) { true } else { false } }
        #expect(status(c) == .failed("The folder “Gone” can’t be found. It may have been moved, renamed or deleted.", isPermission: false))
        try await snapshot(c, "missing")
        finish()
    }

    @Test func openWindowsAreInTheWindowMenu() async throws {
        let c = try await show(folder, .icons, count: 8)
        #expect(NSApp.windowsMenu?.items.contains { $0.title == "Sample Folder" } == true)
        c.window?.close()
        #expect(NSApp.windowsMenu?.items.contains { $0.title == "Sample Folder" } == false)
    }

    @Test func applicationsAndSettingsPictures() async throws {
        guard ProcessInfo.processInfo.environment["FINDERP_SNAPSHOTS"] != nil else { return }
        let c = try await show(URL(fileURLWithPath: "/Applications"), .icons, size: CGSize(width: 580, height: 420))
        try await wait("never loaded") { if case .items = self.status(c) { true } else { false } }
        c.window?.makeKeyAndOrderFront(nil)
        try await snapshot(c, "applications")
        try await snapshot(SettingsWindowController(look: look, preferences: preferences), "settings")
        finish()
    }
}
