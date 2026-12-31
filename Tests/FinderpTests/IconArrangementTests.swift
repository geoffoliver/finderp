import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// Small icons, and icons that stay where they are put.
extension WindowTests.FileCommandTests {
    func icons(_ arrangement: IconArrangement, _ mode: ViewMode = .icons, places: [String: CGPoint]? = nil) async throws -> FolderWindowController {
        let state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode, arrangement: arrangement, iconPlaces: places)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands)
        open.append(c)
        c.window?.orderFront(nil)
        try await wait("folder never loaded") { self.status(c) == .items(4) }
        c.window?.contentView?.layoutSubtreeIfNeeded()
        return c
    }
    func places(_ c: FolderWindowController) -> [String: CGPoint] { c.state?.iconPlaces ?? [:] }
    func arrange(_ arrangement: IconArrangement, _ c: FolderWindowController) {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.representedObject = arrangement.rawValue
        c.arrangeIcons(item)
        c.window?.contentView?.layoutSubtreeIfNeeded()
    }
    func frames(_ c: FolderWindowController) throws -> [CGRect] { try c.tree.root.items.map { try #require(c.iconFrame(for: $0.url)) } }

    /// Presses on one item and drops everything in `names` at a distance from there.
    func dragIcons(_ names: [String], by distance: CGVector, _ c: FolderWindowController, _ mask: NSDragOperation = everything) throws -> Bool {
        let view = try #require(c.content.focusView as? IconCollectionView), urls = names.map(item)
        let start = view.convert(try place(names[0], c), from: nil), end = CGPoint(x: start.x + distance.dx, y: start.y + distance.dy)
        view.pressed = start
        c.content.dragBegan(urls)
        let board = Self.newPasteboard()
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        let info = FakeDrag(board, at: view.convert(end, to: nil), mask, c.window)
        let isAccepted = !view.draggingEntered(info).isEmpty && !view.draggingUpdated(info).isEmpty
        let done = isAccepted && view.performDragOperation(info)
        c.content.dragEnded(done ? .move : [])
        c.window?.contentView?.layoutSubtreeIfNeeded()
        return done
    }

    @Test func iconsStayWhereTheyAreWhenNoLongerKeptArranged() async throws {
        let c = try await icons(.sorted), before = try frames(c)
        #expect(c.state?.arrangement == nil && c.state?.iconPlaces == nil)
        arrange(.free, c)
        #expect(try frames(c) == before)
        #expect(c.state?.arrangement == .free && places(c).count == 4)
        finish()
    }

    @Test func draggingMovesIconsAndIsRemembered() async throws {
        let c = try await icons(.free), before = try frames(c)
        #expect(try dragIcons(["one.txt", "two.txt"], by: CGVector(dx: 30, dy: 100), c))
        let after = try frames(c)
        #expect(after[0] == before[0] && after[1] == before[1])
        #expect(after[2].minX - before[2].minX == 30 && before[2].minY - after[2].minY == 100)
        #expect(!commands.isRunning && !commands.canUndo)
        let again = try await icons(.free, places: places(c))
        #expect(places(again) == places(c))
        try await WindowTests.snapshot(c, "icons-free")
        finish()
    }

    @Test func aFolderCanBeNudgedWhileThePointerIsStillOverIt() async throws {
        let c = try await icons(.free), before = try frames(c)
        #expect(try dragIcons(["Alpha"], by: CGVector(dx: 8, dy: 6), c))
        #expect(try frames(c)[0].minX - before[0].minX == 8)
        #expect(try disk() == ["Alpha", "Beta", "one.txt", "two.txt"])
        finish()
    }

    @Test func onTheGridIconsSnapAndWhenSortedTheyDoNotMove() async throws {
        let c = try await icons(.grid)
        #expect(try dragIcons(["one.txt"], by: CGVector(dx: 10, dy: 120), c))
        #expect(places(c)["one.txt"].map { $0.x == $0.x.rounded() && $0.y == 2 } == true)
        arrange(.sorted, c)
        let sorted = try frames(c)
        #expect(try !dragIcons(["one.txt"], by: CGVector(dx: 10, dy: 120), c))
        #expect(try frames(c) == sorted)
        // The places come back.
        arrange(.grid, c)
        #expect(places(c)["one.txt"]?.y == 2)
        #expect(try frames(c) != sorted)
        finish()
    }

    @Test func droppingAnIconOnAFolderStillMovesItThere() async throws {
        let c = try await icons(.free), a = try place("one.txt", c), b = try place("Beta", c)
        #expect(try dragIcons(["one.txt"], by: CGVector(dx: b.x - a.x, dy: a.y - b.y), c))
        try await wait("not moved") { self.names(c) == ["Alpha", "Beta", "two.txt"] }
        #expect(try disk("Sample/Beta") == ["one.txt"])
        finish()
    }

    @Test func holdingOptionPutsACopyWhereItIsDropped() async throws {
        let c = try await icons(.free)
        #expect(try dragIcons(["one.txt"], by: CGVector(dx: 0, dy: 150), c, .copy))
        try await wait("not copied") { self.selected(c) == ["one copy.txt"] }
        let old = try #require(places(c)["one.txt"]), new = try #require(places(c)["one copy.txt"])
        #expect(new.y > old.y + 2 && abs(new.x - old.x) < 0.1)
        finish()
    }

    @Test func renamedItemsKeepTheirPlacesInEitherView() async throws {
        let c = try await icons(.free, places: ["one.txt": CGPoint(x: 2.5, y: 3)])
        // It must not jump elsewhere while the folder is being read again.
        let before = c.iconFrame(for: item("one.txt"))
        _ = await commands.run(.rename(item("one.txt"), to: "1.txt"))
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let shown = try #require(c.tree.root.items.first { ["1.txt", "one.txt"].contains($0.url.lastPathComponent) })
        let during = c.iconFrame(for: shown.url)
        #expect(before != nil)
        #expect(during == before)
        try await wait("not renamed") { self.names(c).contains("1.txt") }
        #expect(places(c)["1.txt"] == CGPoint(x: 2.5, y: 3))
        c.viewAsList(nil)
        _ = await commands.run(.rename(item("1.txt"), to: "uno.txt"))
        try await wait("not renamed") { self.names(c).contains("uno.txt") }
        #expect(places(c)["uno.txt"] == CGPoint(x: 2.5, y: 3) && places(c)["1.txt"] == nil)
        finish()
    }

    @Test func cleanUpAndSortingTidyOnce() async throws {
        let messy = ["Alpha": CGPoint(x: 1.3, y: 2.2), "Beta": CGPoint(x: 0.2, y: 0.1), "one.txt": CGPoint(x: 2.1, y: 0), "two.txt": CGPoint(x: 0, y: 1)]
        let c = try await icons(.free, places: messy)
        #expect(places(c) == messy && isEnabled(#selector(FolderWindowController.cleanUp(_:)), c))
        c.cleanUp(nil)
        #expect(places(c) == ["Alpha": CGPoint(x: 1, y: 2), "Beta": .zero, "one.txt": CGPoint(x: 2, y: 0), "two.txt": CGPoint(x: 0, y: 1)])
        // The folder is already in this order, but the icons are not.
        let sort = NSMenuItem(title: "", action: #selector(FolderWindowController.sortBy(_:)), keyEquivalent: "")
        sort.representedObject = SortKey.name.rawValue
        #expect(c.validateMenuItem(sort) && sort.state == .off)
        c.sortBy(sort)
        #expect(places(c)["Alpha"] == .zero && places(c)["Beta"] == CGPoint(x: 1, y: 0))
        #expect(c.state?.arrangement == .free)
        arrange(.sorted, c)
        #expect(!isEnabled(#selector(FolderWindowController.cleanUp(_:)), c))
        #expect(c.validateMenuItem(sort) && sort.state == .on)
        c.viewAsList(nil)
        #expect(!isEnabled(#selector(FolderWindowController.cleanUp(_:)), c) && !isEnabled(#selector(FolderWindowController.arrangeIcons(_:)), c))
        finish()
    }

    @Test func iconsFarToTheRightCanBeScrolledTo() async throws {
        let c = try await icons(.free, places: ["two.txt": CGPoint(x: 9, y: 0)])
        #expect(c.content.focusView.frame.width >= 1280)
        #expect(c.iconFrame(for: item("two.txt")) == nil)
        select("two.txt", in: c)
        c.content.scrollToSelection()
        #expect(c.iconFrame(for: item("two.txt")) != nil)
        // The contents are no wider than they need to be once it comes back.
        arrange(.sorted, c)
        let scroll = try #require(c.content.focusView.enclosingScrollView)
        #expect(c.content.focusView.frame.width == scroll.contentSize.width && scroll.contentView.bounds.minX == 0)
        finish()
    }

    @Test func smallIconsHaveTheirNamesBeside() async throws {
        let c = try await icons(.sorted, .smallIcons), view = c.content.focusView
        let icon = try #require(c.iconFrame(for: item("one.txt")))
        #expect(icon.width == 16 && icon.height == 16)
        #expect(c.state?.viewMode == .smallIcons)
        // The name is to the right of the icon, and clicks reach it.
        let at = view.convert(try place("one.txt", c), from: nil), beside = CGPoint(x: at.x + 20, y: at.y)
        #expect((view as? IconCollectionView)?.indexPathForItem(at: beside)?.item == 2)
        #expect(view.hitTest(view.convert(beside, to: view.superview)) is IconCellView)
        select("one.txt", in: c)
        c.renameSelection(nil)
        let editor = try #require(editor(c))
        #expect(editor.frame.minX >= at.x + 6 && abs(editor.frame.midY - at.y) <= 2)
        c.content.renamer.end(commit: false)
        try await WindowTests.snapshot(c, "icons-small")
        c.viewAsIcons(nil)
        c.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(selected(c) == ["one.txt"])
        #expect(c.iconFrame(for: item("one.txt"))?.width == 32)
        finish()
    }

    /// Measured from Mac OS 9: columns 192 apart, rows 24, icons 4 from the top, and names 18 from the icon's left.
    @Test func smallIconsAreSpacedAsInMacOS9() async throws {
        let c = try await icons(.sorted, .smallIcons), view = c.content.focusView, f = try frames(c)
        #expect(f[1].minX - f[0].minX == 192 && f[0].minY - f[2].minY == 24)
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)), scale = CGFloat(rep.pixelsWide) / view.bounds.width
        view.cacheDisplay(in: view.bounds, to: rep)
        func isDark(_ x: Int, _ y: Int) -> Bool {
            // The view draws no background, so empty space is clear.
            let color = rep.colorAt(x: Int((CGFloat(x) + 0.5) * scale), y: Int((CGFloat(y) + 0.5) * scale))?.usingColorSpace(.deviceRGB)
            return color.map { $0.alphaComponent > 0.5 && $0.brightnessComponent < 0.5 } ?? false
        }
        let corner = view.convert(c.window!.convertPoint(fromScreen: CGPoint(x: f[0].minX, y: f[0].maxY)), from: nil), left = Int(corner.x), top = Int(corner.y)
        #expect(top == 4)
        // The first letter is the A of Alpha, whose capital is 8 tall.
        let columns = (left + 17..<left + 40).filter { x in (top..<top + 16).contains { isDark(x, $0) } }
        let rows = (top - 4..<top + 20).filter { y in (left + 17..<left + 24).contains { isDark($0, y) } }
        #expect(columns.first == left + 18)
        #expect(rows.first == top + 3 && rows.last == top + 10)
        finish()
    }

    @Test func arrangementIsInTheViewMenu() throws {
        let view = try #require(NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu)
        #expect(view.items.contains { $0.title == "as Small Icons" } && view.items.contains { $0.title == "Clean Up" })
        #expect(view.items.first { $0.title == "Arrange Icons" }?.submenu?.items.map(\.title) == ["Keep Arranged", "Snap to Grid", "Place Anywhere"])
    }
}
