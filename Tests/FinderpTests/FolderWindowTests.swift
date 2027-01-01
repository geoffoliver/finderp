import AppKit
import Testing
@testable import Finderp
import FinderpCore
import FinderpSkin

/// Uses real windows on temporary folders. Set FINDERP_SNAPSHOTS to a folder
/// to also save pictures of them.
extension WindowTests { @MainActor @Suite(.serialized) final class FolderWindowTests {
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

    func snapshot(_ c: NSWindowController, _ name: String) async throws { try await WindowTests.snapshot(c, name) }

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
        #expect(menu.items.suffix(2).map(\.title) == [FileManager.default.displayName(atPath: "/"), FolderPath.computer.displayName])
        #expect(menu.items.allSatisfy { $0.image != nil })
        menu.performActionForItem(at: 1)
        #expect(opened?.path == folder.deletingLastPathComponent().path)
        menu.performActionForItem(at: menu.items.count - 1)
        #expect(opened == FolderPath.computer)
        finish()
    }

    @Test func theComputerWindowIsNamedAfterTheMac() async throws {
        let c = try await show(FolderPath.computer, .icons)
        try await wait("never loaded") { if case .items = self.status(c) { true } else { false } }
        #expect(c.window?.title == FolderPath.computer.displayName && c.window?.title != "Volumes")
        try await wait("no icon for the startup disk") { c.iconFrame(for: URL(fileURLWithPath: "/")) != nil }
        let up = NSMenuItem(title: "", action: #selector(FolderWindowController.openEnclosingFolder(_:)), keyEquivalent: "")
        #expect(!c.validateMenuItem(up))
        try await snapshot(c, "computer")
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

    // MARK: Expanding

    func names(_ table: ListOutlineView) -> [String] {
        (0..<table.numberOfRows).compactMap { table.node(at: $0) }.map { String(repeating: ".", count: $0.depth) + ($0.item?.name ?? "[note]") }
    }
    func list(_ c: FolderWindowController) throws -> ListOutlineView { try #require(find(ListOutlineView.self, in: c.window?.contentView)) }
    func select(_ name: String, _ table: ListOutlineView, extend: Bool = false) throws {
        let row = try #require((0..<table.numberOfRows).first { table.node(at: $0)?.item?.name == name })
        table.selectRowIndexes([row], byExtendingSelection: extend)
    }
    func arrow(_ right: Bool, option: Bool = false, _ c: FolderWindowController) throws -> NSEvent {
        let text = right ? "\u{F703}" : "\u{F702}"
        return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: option ? [.option, .function, .numericPad] : [.function, .numericPad],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c.window!.windowNumber, context: nil,
                                             characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: right ? 124 : 123))
    }
    /// Projects holds Old, which holds a file, and one file of its own.
    func fillProjects() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Projects/Old"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("Projects/Old/ancient"))
        try Data().write(to: folder.appendingPathComponent("Projects/plan"))
    }

    @Test func arrowKeysExpandAndCollapse() async throws {
        try fillProjects()
        let c = try await show(folder, .list, count: 8), table = try list(c)
        try select("Projects", table)
        table.keyDown(with: try arrow(true, c))
        try await wait("never expanded") { self.names(table).contains(".plan") }
        #expect(names(table).contains(".Old") && !names(table).contains("..ancient"))
        #expect(table.selectedRowIndexes.map { table.node(at: $0)?.item?.name } == ["Projects"])
        #expect(status(c) == .items(10))
        table.keyDown(with: try arrow(false, c))
        #expect(table.numberOfRows == 8 && status(c) == .items(8))
        table.keyDown(with: try arrow(true, option: true, c))
        try await wait("inside never expanded") { self.names(table).contains("..ancient") }
        try select("ancient", table, extend: true)
        try await snapshot(c, "expanded")
        finish()
    }

    /// Measured from docs/reference/list-expanded.png, two levels deep.
    @Test func onlyTheNameOfASelectedItemIsHighlighted() async throws {
        let inner = folder.appendingPathComponent("Projects/Old")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data().write(to: inner.appendingPathComponent("pluginreg.dat"))
        let c = try await show(folder, .list, count: 8), table = try list(c)
        try select("Projects", table)
        table.keyDown(with: try arrow(true, option: true, c))
        try await wait("never expanded") { self.names(table).contains("..pluginreg.dat") }
        try select("pluginreg.dat", table)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let row = try #require(table.rowView(atRow: table.selectedRow, makeIfNecessary: true))
        let rep = try #require(row.bitmapImageRepForCachingDisplay(in: row.bounds))
        row.cacheDisplay(in: row.bounds, to: rep)
        let scale = rep.pixelsWide / Int(row.bounds.width)
        func isBlack(_ x: Int, _ y: Int) -> Bool { rep.colorAt(x: x * scale, y: y * scale)!.brightnessComponent < 0.1 }
        #expect((80..<214).filter { isBlack($0, 2) } == Array(89...154))
        #expect((0..<19).filter { isBlack(89, $0) } == Array(2...14))
        // The top of the "p", which shows the row through the box.
        #expect((89..<97).map { isBlack($0, 6) } == [true, true, false, false, false, true, true, true])
        finish()
    }

    @Test func clickingATriangleExpandsWithoutSelecting() async throws {
        try fillProjects()
        let c = try await show(folder, .list, count: 8), table = try list(c)
        let row = try #require((0..<8).first { table.node(at: $0)?.item?.name == "Projects" })
        let at = table.convert(CGPoint(x: 10, y: table.rect(ofRow: row).midY), to: nil)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: c.window!.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        table.mouseDown(with: click)
        try await wait("never expanded") { self.names(table).contains(".plan") }
        #expect(table.selectedRowIndexes.isEmpty)
        table.mouseDown(with: click)
        #expect(table.numberOfRows == 8)
        finish()
    }

    @Test func itemsInsideExpandedFoldersOpenAndHaveIconFrames() async throws {
        try fillProjects()
        let c = try await show(folder, .list, count: 8), table = try list(c)
        try select("Projects", table)
        table.keyDown(with: try arrow(true, c))
        try await wait("never expanded") { self.names(table).contains(".plan") }
        try select("plan", table)
        try select("photo.png", table, extend: true)
        var opened: [String] = []
        c.onOpen = { opened = $0.map(\.name) }
        c.openSelection(nil)
        #expect(Set(opened) == ["plan", "photo.png"])
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let inner = try #require(c.iconFrame(for: folder.appendingPathComponent("Projects/plan")))
        let outer = try #require(c.iconFrame(for: folder.appendingPathComponent("Projects")))
        #expect(inner.minX == outer.minX + ListLayout.step)
        finish()
    }

    @Test func expansionIsSavedAndRestored() async throws {
        try fillProjects()
        let c = try await show(folder, .list, count: 8), table = try list(c)
        var saved: FolderViewState?
        c.onStateChange = { saved = $0 }
        try select("Projects", table)
        table.keyDown(with: try arrow(true, c))
        #expect(saved?.expandedFolders == ["Projects"])
        c.viewAsIcons(nil)
        #expect(saved?.expandedFolders == ["Projects"])
        c.window?.close()
        let again = FolderWindowController(folder: folder, state: try #require(saved), look: look, preferences: preferences)
        open.append(again)
        again.window?.orderFront(nil)
        again.viewAsList(nil)
        let restored = try list(again)
        try await wait("not restored") { self.names(restored).contains(".plan") }
        finish()
    }

    @Test func refreshKeepsSelectionAndPlace() async throws {
        try fillProjects()
        for i in 100..<160 { try Data().write(to: folder.appendingPathComponent("Projects/file \(i)")) }
        let c = try await show(folder, .list, count: 8), table = try list(c)
        try select("Projects", table)
        table.keyDown(with: try arrow(true, c))
        try await wait("never expanded") { table.numberOfRows > 60 }
        try await Task.sleep(for: .milliseconds(500))
        try select("file 130", table)
        let row = table.selectedRow, clip = try #require(table.enclosingScrollView?.contentView)
        table.scrollRowToVisible(row)
        let gap = table.rect(ofRow: row).minY - clip.bounds.minY
        try Data().write(to: folder.appendingPathComponent("Projects/a new one"))
        try await wait("change not noticed") { self.names(table).contains(".a new one") }
        #expect(table.selectedRow == row + 1)
        #expect(table.rect(ofRow: table.selectedRow).minY - clip.bounds.minY == gap)
        finish()
    }

    @Test func unreadableFoldersSaySoInTheList() async throws {
        let locked = folder.appendingPathComponent("Letters")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let c = try await show(folder, .list, count: 8), table = try list(c)
        try select("Letters", table)
        table.keyDown(with: try arrow(true, c))
        try await wait("no explanation") { self.names(table).contains(".[note]") }
        try await snapshot(c, "unreadable")
        table.selectAll(nil)
        #expect(table.selectedRowIndexes.count == 8)
        finish()
    }

    @Test func theSortButtonReversesTheOrder() async throws {
        let c = try await show(folder, .list, count: 8), table = try list(c)
        let before = names(table), button = try #require(find(SortButtonView.self, in: c.window?.contentView))
        _ = button.accessibilityPerformPress()
        #expect(names(table) == before.reversed())
        #expect(button.sort() == FolderSort(key: .name, ascending: false))
        finish()
    }

    @Test func openFoldersAreMarkedInOtherWindows() async throws {
        let inside = folder.appendingPathComponent("Projects")
        #expect(!OpenFolders.shared.contains(inside))
        let c = try await show(folder, .list, count: 8), other = try await show(inside, .icons)
        #expect(OpenFolders.shared.contains(inside))
        try await snapshot(c, "open-folder")
        c.viewAsIcons(nil)
        try await snapshot(c, "open-folder-icons")
        other.window?.close()
        #expect(!OpenFolders.shared.contains(inside))
        finish()
    }

    @Test func datesIncludeTheWeekday() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2021, month: 2, day: 24, hour: 11, minute: 7)))
        let text = ListCellView.string(date, relative: true)
        if Locale.current.identifier.hasPrefix("en_US") { #expect(text == "Wed, Feb 24, 2021, 11:07 AM") }
        #expect(ListCellView.string(.now, relative: true) != ListCellView.string(.now, relative: false))
        #expect(ListCellView.string(nil, relative: true) == "—")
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

    @Test func bothMenusSortByEveryKey() async throws {
        let all = ["Sort by Name", "Sort by Date Modified", "Sort by Date Created", "Sort by Size", "Sort by Kind"]
        func sorts(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).filter { $0.title.hasPrefix("Sort by") } }
        let c = try await show(folder, .icons, count: 8)
        #expect(sorts(MainMenu.build().items.first { $0.title == "View" }?.submenu).map(\.title) == all)
        let items = sorts(c.contextMenu(onItems: false).items.first { $0.title == "View" }?.submenu)
        #expect(items.map(\.title) == all)
        let created = try #require(items.first { $0.title == "Sort by Date Created" })
        c.sortBy(created)
        #expect(c.state?.sort == FolderSort(key: .created))
        #expect(c.validateMenuItem(created) && created.state == .on)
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
} }
