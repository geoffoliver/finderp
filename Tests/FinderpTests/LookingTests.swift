import AppKit
import Quartz
import Testing
@testable import Finderp
@testable import FinderpCore

/// Open With, Quick Look, Get Info and labels.
extension WindowTests.FileCommandTests {
    private typealias Folder = FolderWindowController
    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
    func labelItem(_ color: Int, _ c: FolderWindowController) throws -> NSMenuItem {
        let item = try #require(Labels.menu(target: c).items.first { $0.tag == color })
        item.isEnabled = c.validateMenuItem(item)
        return item
    }

    // MARK: Copying pathnames

    private func pathnameItem(_ c: FolderWindowController) -> (title: String, isEnabled: Bool) {
        let item = NSMenuItem(title: "", action: #selector(Folder.copyPathname(_:)), keyEquivalent: "")
        let isEnabled = c.validateMenuItem(item)
        return (item.title, isEnabled)
    }

    @Test(arguments: [ViewMode.icons, .list]) func pathnamesAreCopiedAsText(mode: ViewMode) async throws {
        let board = NSPasteboard(name: NSPasteboard.Name("FinderpTests-\(UUID())"))
        defer { board.releaseGlobally() }
        commands.pasteboard = board
        let c = try await show(mode)
        select("one.txt", in: c)
        #expect(pathnameItem(c) == ("Copy “one.txt” as Pathname", true))
        c.copyPathname(nil)
        #expect(board.string(forType: .string) == file("one.txt").path && !board.hasFiles)
        // A folder's has no slash at the end.
        select("Alpha", "two.txt", in: c)
        #expect(pathnameItem(c) == ("Copy 2 Items as Pathnames", true))
        c.copyPathname(nil)
        #expect(board.string(forType: .string) == file("Alpha").path + "\n" + file("two.txt").path)
        // With nothing selected, it means the folder itself.
        c.content.selectedURLs = []
        #expect(pathnameItem(c) == ("Copy “Sample” as Pathname", true))
        c.copyPathname(nil)
        #expect(board.string(forType: .string) == folder.path)
        c.content.beginRenaming(try #require(c.tree.root.items.first).url, typed: nil)
        #expect(pathnameItem(c) == ("Copy as Pathname", false))
        c.content.renamer.end(commit: false)
        finish()
    }

    /// macOS swaps two neighbours in a menu that differ only by Option.
    @Test func holdingOptionTurnsCopyIntoCopyAsPathname() async throws {
        func check(_ items: [NSMenuItem], extra: NSEvent.ModifierFlags) throws {
            let i = try #require(items.firstIndex { $0.title == "Copy" }), copy = items[i], other = items[i + 1]
            #expect(other.action == #selector(Folder.copyPathname(_:)) && other.isAlternate && !copy.isAlternate)
            #expect(copy.keyEquivalent == other.keyEquivalent)
            #expect(copy.keyEquivalentModifierMask == extra && other.keyEquivalentModifierMask == extra.union(.option))
        }
        let edit = try #require(MainMenu.build().items.first { $0.title == "Edit" }?.submenu)
        try check(edit.items, extra: .command)
        #expect(edit.items.first { $0.isAlternate }?.keyEquivalent == "c")
        let c = try await show(.icons)
        select("one.txt", in: c)
        try check(c.contextMenu(onItems: true).items, extra: [])
        finish()
    }

    // MARK: Labels

    @Test(arguments: [ViewMode.icons, .list]) func labelsAreSetShownAndUndone(mode: ViewMode) async throws {
        let c = try await show(mode)
        select("one.txt", "Alpha", in: c)
        #expect(try labelItem(0, c).state == .on && labelItem(6, c).state == .off)
        c.setLabel(try labelItem(6, c))
        try await wait("not shown") { c.usableItems.map(\.labelColor) == [6, 6] && self.commands.canUndo }
        #expect(selected(c) == ["Alpha", "one.txt"] && commands.undoTitle == "Undo Label")
        #expect(try URL(fileURLWithPath: file("one.txt").path).resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Red"])
        try await WindowTests.snapshot(c, "labels-\(mode)")
        // One of the two has it, so choosing it again adds it to the other.
        select("one.txt", "two.txt", in: c)
        #expect(try labelItem(6, c).state == .mixed && labelItem(0, c).state == .off)
        c.setLabel(try labelItem(6, c))
        try await wait("not added") { c.usableItems.map(\.tags) == [["Red"], ["Red"]] && self.commands.canUndo }
        #expect(try labelItem(6, c).state == .on)
        c.setLabel(try labelItem(6, c))
        try await wait("not removed") { c.usableItems.allSatisfy { $0.tags.isEmpty } && self.commands.canUndo }
        c.undoFiles()
        try await wait("not undone") { c.usableItems.map(\.tags) == [["Red"], ["Red"]] && self.commands.canUndo }
        c.setLabel(try labelItem(0, c))
        try await wait("not cleared") { c.usableItems.allSatisfy { $0.labelColor == 0 } }
        #expect(told.isEmpty)
        finish()
    }

    @Test func theLabelMenuUsesTheMacsOwnNames() async throws {
        let c = try await show(.icons), items = Labels.menu(target: c).items
        #expect(items.map(\.title) == ["None"] + Labels.order.map { NSWorkspace.shared.fileLabels[$0] })
        #expect(items.dropFirst().allSatisfy { $0.image != nil })
        #expect(try !labelItem(6, c).isEnabled)
        finish()
    }

    @Test func aLabelTintsTheIconAndNothingAroundIt() throws {
        let image = NSImage(size: CGSize(width: 16, height: 16), flipped: true) { _ in
            NSColor.white.setFill()
            CGRect(x: 0, y: 0, width: 8, height: 16).fill()
            return true
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.drawIcon(in: CGRect(x: 0, y: 0, width: 16, height: 16), selected: false, tint: NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        let inside = try #require(rep.colorAt(x: 3, y: 8)), outside = try #require(rep.colorAt(x: 12, y: 8))
        #expect(inside.redComponent > 0.95 && inside.greenComponent < 0.1 && inside.alphaComponent > 0.95)
        #expect(outside.alphaComponent < 0.05)
    }

    /// Folders are blue already, which must not spoil a yellow label.
    @Test func everyLabelLooksLikeItsColour() async throws {
        for color in Labels.order {
            let name = try #require(Labels.tag(color)).name
            try FileManager.default.createDirectory(at: file("Folder \(name)"), withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: file("App \(name)"), withDestinationURL: URL(fileURLWithPath: "/System/Applications/Calendar.app"))
            try Data().write(to: file("Text \(name).txt"))
            _ = await commands.run(.label(["Folder \(name)", "App \(name)", "Text \(name).txt"].map(file), .add(Labels.tag(color)!)))
        }
        let c = try await show(.icons, count: 25), view = c.content.focusView
        c.window?.setFrame(CGRect(x: 100, y: 100, width: 1100, height: 500), display: true)
        try await WindowTests.snapshot(c, "label-colours")
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)), scale = CGFloat(rep.pixelsWide) / view.bounds.width
        view.cacheDisplay(in: view.bounds, to: rep)
        for color in Labels.order where color != 1 {
            let wanted = try #require(Labels.color(color)?.usingColorSpace(.deviceRGB)), name = Labels.tag(color)!.name
            let icon = try #require(c.iconFrame(for: file("Folder \(name)"))), at = view.convert(c.window!.convertPoint(fromScreen: icon.origin), from: nil)
            // The middle of the folder's front, below the point the frame starts from.
            let seen = try #require(rep.colorAt(x: Int((at.x + 12) * scale), y: Int((at.y - 14) * scale))?.usingColorSpace(.deviceRGB))
            let gap = abs(seen.hueComponent - wanted.hueComponent)
            #expect(min(gap, 1 - gap) < 0.05 && seen.saturationComponent > 0.2, "\(name): \(seen)")
        }
        finish()
    }

    // MARK: Open With

    @Test func openWithListsApplicationsAndPassesTheChoiceOn() async throws {
        let c = try await show(.icons)
        var opened: [([String], URL?)] = []
        c.onOpenWith = { opened.append(($0.map(\.name), $1)) }
        let menu = OpenWithMenu { [weak c] in c }
        menu.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == ["Nothing Selected"])
        select("one.txt", "two.txt", in: c)
        menu.menuNeedsUpdate(menu)
        await menu.looking?.value
        let choices = menu.items.filter { $0.representedObject is URL }
        #expect(!choices.isEmpty && choices[0].title.hasSuffix("(default)") && choices[0].image != nil)
        #expect(menu.items.last?.title == "Other…")
        let edit = try #require(choices.first { ($0.representedObject as? URL)?.lastPathComponent == "TextEdit.app" })
        c.openWithApp(edit)
        c.openWithOther(nil)
        #expect(opened.map(\.0) == [["one.txt", "two.txt"], ["one.txt", "two.txt"]])
        #expect(opened.first?.1?.lastPathComponent == "TextEdit.app" && opened.last?.1 == nil)
        finish()
    }

    @Test func openWithOffersOnlyWhatSuitsEveryItemAndFollowsAliases() async throws {
        try FileManager.default.createSymbolicLink(at: file("link"), withDestinationURL: file("one.txt"))
        let text = await OpeningApp.all(for: [file("one.txt")]).map(\.url), link = await OpeningApp.all(for: [file("link")]).map(\.url)
        #expect(!text.isEmpty && link == text)
        let both = await OpeningApp.all(for: [file("one.txt"), file("Alpha")]).map(\.url), folders = await OpeningApp.all(for: [file("Alpha")]).map(\.url)
        #expect(Set(both) == Set(text).intersection(folders))
    }

    // MARK: Quick Look

    @Test(arguments: [ViewMode.icons, .list]) func spaceIsQuickLookExceptWhileTypingAName(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView
        var toggled = 0
        c.togglePreview = { toggled += 1 }
        #expect(!isEnabled(#selector(Folder.quickLook(_:)), c))
        select("one.txt", in: c)
        #expect(isEnabled(#selector(Folder.quickLook(_:)), c))
        view.keyDown(with: try key(" ", code: 49, c))
        #expect(toggled == 1)
        view.keyDown(with: try key("t", code: 17, c))
        view.keyDown(with: try key(" ", code: 49, c))
        #expect(toggled == 1)
        select("one.txt", in: c)
        c.renameSelection(nil)
        #expect(!isEnabled(#selector(Folder.quickLook(_:)), c))
        try editing(c).keyDown(with: try key(" ", code: 49, c))
        #expect(toggled == 1)
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func thePreviewFollowsTheSelection(mode: ViewMode) async throws {
        let c = try await show(mode)
        // Made, but never shown.
        let panel = try #require(QLPreviewPanel.shared())
        select("one.txt", in: c)
        #expect(c.acceptsPreviewPanelControl(panel))
        c.beginPreviewPanelControl(panel)
        func shown() -> [String?] { (0..<c.numberOfPreviewItems(in: panel)).map { c.previewPanel(panel, previewItemAt: $0)?.previewItemURL?.lastPathComponent } }
        #expect(shown() == ["one.txt"])
        #expect(c.previewPanel(panel, sourceFrameOnScreenFor: c.previewPanel(panel, previewItemAt: 0)) == c.iconFrame(for: file("one.txt")))
        let next = try key(String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!), code: 125, c), other = try key("x", code: 7, c)
        select("Alpha", in: c)
        #expect(shown() == ["Alpha"])
        #expect(c.previewPanel(panel, handle: next) && !c.previewPanel(panel, handle: other))
        #expect(shown().count == 1 && shown() == selected(c))
        select("one.txt", "two.txt", in: c)
        #expect(shown() == ["one.txt", "two.txt"])
        c.endPreviewPanelControl(panel)
        select("Alpha", in: c)
        #expect(c.previewed.isEmpty)
        finish()
    }

    // MARK: Get Info

    @Test func getInfoIsAboutTheSelectionOrTheFolder() async throws {
        let c = try await show(.icons)
        var asked: [[String]] = []
        c.onInfo = { asked.append($0.map(\.lastPathComponent)) }
        c.getInfo(nil)
        select("one.txt", "Alpha", in: c)
        c.getInfo(nil)
        #expect(asked == [["Sample"], ["Alpha", "one.txt"]])
        c.renameSelection(nil)
        select("one.txt", in: c)
        c.renameSelection(nil)
        #expect(!isEnabled(#selector(Folder.getInfo(_:)), c))
        finish()
    }

    @Test func finderIsAskedForInfoAndItsSilenceIsExplained() async throws {
        let app = app()
        var asked: [[URL]] = [], answers = true
        app.askForInfo = { asked.append($0); return answers }
        app.openFolder(folder)
        try await wait("never opened") { app.windows[self.folder.path]?.tree.root.phase == .loaded }
        let c = try #require(app.windows[folder.path])
        select("one.txt", "two.txt", in: c)
        c.getInfo(nil)
        #expect(asked.map { $0.map(\.lastPathComponent) } == [["one.txt", "two.txt"]] && told.isEmpty)
        answers = false
        c.getInfo(nil)
        #expect(told == ["Get Info could not be opened."])
        c.window?.close()
    }

    @Test func menuBarHasTheNewCommands() throws {
        let menu = try #require(MainMenu.build().items.first { $0.submenu?.title == "File" }?.submenu)
        func item(_ title: String) throws -> NSMenuItem { try #require(menu.items.first { $0.title == title }) }
        #expect(try item("Get Info").keyEquivalent == "i" && item("Quick Look").keyEquivalent == "y")
        #expect(try item("Open With").submenu is OpenWithMenu && item("Label").submenu?.items.count == 8)
    }
}
