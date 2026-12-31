import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// The Find window, on the sample folder.
extension WindowTests.FileCommandTests {
    private typealias Find = FindWindowController
    private func finder(_ change: (inout FileSearcher) -> Void = { _ in }) -> FindWindowController {
        var searcher = FileSearcher()
        searcher.spotlight = { _, _, _ in [] }
        change(&searcher)
        let c = FindWindowController(searcher: searcher, look: look, preferences: preferences, commands: commands)
        open.append(c)
        return c
    }
    private func names(_ c: FindWindowController) -> [String] {
        (0..<c.table.numberOfRows).compactMap { (c.table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue }
    }
    private func look(for text: String, _ c: FindWindowController) async throws {
        c.field.stringValue = text
        c.find(nil)
        try await wait("never finished") { c.search.phase != .looking }
    }
    private func choose(_ rows: Int..., in c: FindWindowController) { c.table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false) }
    private func allows(_ action: Selector, _ c: FindWindowController) -> Bool { c.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }

    @Test func findingListsWhatMatches() async throws {
        let c = finder()
        c.show(from: folder)
        #expect(c.places.titleOfSelectedItem == "Sample" && c.places.itemTitles.contains("All Local Disks"))
        #expect(!c.stopButton.isEnabled && c.status.stringValue.isEmpty)
        try await look(for: "n", c)
        #expect(names(c) == ["inner", "one.txt"] && c.status.stringValue == "2 items found.")
        #expect(c.text(c.search.items[0], .place).hasSuffix("/Sample/Alpha"))
        try await WindowTests.snapshot(c, "find")
        try await look(for: "nowhere", c)
        #expect(names(c).isEmpty && c.status.stringValue == "Nothing was found.")
        finish()
    }

    @Test func foundItemsCanBeUsed() async throws {
        let c = finder()
        var opened: [String] = [], shown: [String] = [], asked: [String] = [], previews = 0
        c.onOpen = { opened += $0.map(\.name) }
        c.onShow = { shown.append($0.name) }
        c.onInfo = { asked += $0.map(\.lastPathComponent) }
        c.togglePreview = { previews += 1 }
        c.show(from: folder)
        try await look(for: "n", c)
        for action in [#selector(Find.openSelection(_:)), #selector(Find.openEnclosingFolder(_:)), #selector(Find.copy(_:)), #selector(Find.getInfo(_:)), #selector(Find.quickLook(_:))] {
            choose(in: c)
            #expect(!allows(action, c), "\(action)")
            choose(1, in: c)
            #expect(allows(action, c), "\(action)")
        }
        c.openSelection(nil); c.openEnclosingFolder(nil); c.getInfo(nil); c.quickLook(nil); c.copy(nil)
        #expect(opened == ["one.txt"] && shown == ["one.txt"] && asked == ["one.txt"] && previews == 1)
        #expect(commands.pasteboard.fileURLs.map(\.lastPathComponent) == ["one.txt"])
        choose(0, 1, in: c)
        #expect(!allows(#selector(Find.openEnclosingFolder(_:)), c))
        c.copyPathname(nil)
        #expect(commands.pasteboard.string(forType: .string) == "\(folder.path)/Alpha/inner\n\(folder.path)/one.txt")
        finish()
    }

    @Test func theSelectionFollowsItsItems() async throws {
        let c = finder()
        c.show(from: folder)
        try await look(for: "n", c)
        choose(1, in: c)
        c.table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: false)]
        try await wait("never sorted") { self.names(c) == ["one.txt", "inner"] }
        #expect(c.table.selectedRowIndexes == [0])
        _ = await commands.run(.trash([folder.appendingPathComponent("Alpha")]))
        try await wait("still listed") { self.names(c) == ["one.txt"] }
        _ = await commands.run(.rename(folder.appendingPathComponent("one.txt"), to: "won.txt"))
        try await wait("not renamed") { self.names(c) == ["won.txt"] }
        finish()
    }

    @Test func aSearchThatIsStuckCanBeStopped() async throws {
        let hold = DispatchSemaphore(value: 0)
        defer { hold.signal() }
        let c = finder { $0.willRead = { if $0.hasSuffix("/Alpha") { hold.wait() } } }
        c.show(from: folder)
        c.field.stringValue = "n"
        c.find(nil)
        try await wait("nothing found") { self.names(c) == ["one.txt"] }
        #expect(c.stopButton.isEnabled && c.status.stringValue == "Looking… 1 item so far")
        // Asking again while looking keeps the place that is being searched.
        c.show(from: folder.appendingPathComponent("Beta"))
        #expect(c.places.titleOfSelectedItem == "Sample")
        c.stop(nil)
        #expect(!c.stopButton.isEnabled && c.status.stringValue == "Stopped. 1 item found.")
        finish()
    }

    @Test func showInFolderOpensItAndSelectsTheItem() async throws {
        let app = app()
        app.showFound(try FileItem(url: folder.appendingPathComponent("Alpha/inner")))
        try await wait("never opened") { app.windows[self.folder.path + "/Alpha"].map { self.selected($0) == ["inner"] } ?? false }
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func findIsInTheFileMenu() {
        let item = MainMenu.build().items.first { $0.submenu?.title == "File" }?.submenu?.items.first { $0.title == "Find…" }
        #expect(item?.keyEquivalent == "f" && item?.keyEquivalentModifierMask == .command && item?.action == #selector(AppDelegate.find(_:)))
    }
}
