import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// Copy and paste, drag and drop, and folders that open during a drag.
/// AppKit's own dragging cannot run in tests, so these call what it would call.
extension WindowTests.FileCommandTests {
    var beta: URL { folder.appendingPathComponent("Beta") }
    /// AppKit's own unique names can repeat between processes, and the parts of the tests run side by side.
    static func newPasteboard() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("FinderpTests-\(UUID())")) }
    /// Never the real clipboard, which belongs to whoever is using this Mac.
    func usePasteboard() -> NSPasteboard {
        let board = Self.newPasteboard()
        commands.pasteboard = board
        return board
    }
    func contents(_ board: NSPasteboard) -> [String] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.lastPathComponent).sorted()
    }

    // MARK: Copy and paste

    @Test(arguments: [ViewMode.icons, .list]) func copyThenPasteIntoAnotherWindow(mode: ViewMode) async throws {
        let board = usePasteboard(), c = try await show(mode), other = try await show(mode, beta, count: 0)
        #expect(!isEnabled(#selector(FolderWindowController.copy(_:)), c) && !isEnabled(#selector(FolderWindowController.paste(_:)), other))
        select("one.txt", "Alpha", in: c)
        c.copy(nil)
        #expect(contents(board) == ["Alpha", "one.txt"])
        // Text fields and Terminal can take the names.
        #expect(board.pasteboardItems?.compactMap { $0.string(forType: .string) }.sorted() == ["Alpha", "one.txt"])
        #expect(isEnabled(#selector(FolderWindowController.paste(_:)), other))
        other.paste(nil)
        try await wait("not selected") { self.selected(other) == ["Alpha", "one.txt"] }
        #expect(try disk("Sample/Beta/Alpha") == ["inner"] && disk().count == 4)
        finish()
    }

    @Test func pastingInPlaceDuplicatesAndMoveHereMoves() async throws {
        _ = usePasteboard()
        let c = try await show(.icons), other = try await show(.icons, beta, count: 0)
        select("one.txt", in: c)
        c.copy(nil)
        c.paste(nil)
        try await wait("not selected") { self.selected(c) == ["one copy.txt"] }
        other.moveHere(nil)
        try await wait("not selected") { self.selected(other) == ["one.txt"] }
        #expect(try disk() == ["Alpha", "Beta", "one copy.txt", "two.txt"])
        #expect(commands.undoTitle == "Undo Move")
        finish()
    }

    @Test func copyAndPasteBelongToTheNameBeingEdited() async throws {
        let board = usePasteboard(), c = try await show(.icons)
        select("one.txt", in: c)
        c.copy(nil)
        c.renameSelection(nil)
        for action in [#selector(FolderWindowController.copy(_:)), #selector(FolderWindowController.paste(_:)), #selector(FolderWindowController.moveHere(_:))] {
            #expect(!isEnabled(action, c))
        }
        #expect(NSApp.target(forAction: #selector(NSText.copy(_:)), to: nil, from: nil) as? FolderWindowController == nil)
        #expect(contents(board) == ["one.txt"])
        finish()
    }

    @Test func theComputerCannotBePastedInto() async throws {
        let board = usePasteboard()
        board.clearContents()
        board.writeObjects([folder as NSURL])
        let c = FolderWindowController(folder: FolderPath.computer, state: FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320)),
                                       look: look, preferences: preferences, commands: commands)
        open.append(c)
        try await wait("never loaded") { !c.tree.root.items.isEmpty }
        #expect(!isEnabled(#selector(FolderWindowController.paste(_:)), c))
        finish()
    }

    @Test func pasteShortcutsAreInTheMenuBar() throws {
        let edit = try #require(NSApp.mainMenu?.items.first { $0.title == "Edit" }?.submenu)
        let move = try #require(edit.items.first { $0.title == "Move Here" })
        #expect(move.keyEquivalent == "v" && move.keyEquivalentModifierMask == [.command, .option])
        #expect(edit.items.contains { $0.action == #selector(FolderWindowController.paste(_:)) && $0.keyEquivalentModifierMask == .command })
    }

    /// A long copy must not take the selection from someone who has moved on.
    @Test func newItemsAreNotSelectedOnceSomethingElseIs() async throws {
        let board = usePasteboard(), c = try await show(.icons)
        try Data().write(to: beta.appendingPathComponent("two.txt"))
        board.clearContents()
        board.writeObjects([beta.appendingPathComponent("two.txt") as NSURL])
        select("one.txt", in: c)
        var isAsking = false
        let (answers, answer) = AsyncStream<ConflictAnswer>.makeStream()
        commands.ask = { _ in
            isAsking = true
            for await answer in answers { return answer }
            return ConflictAnswer(.stop)
        }
        c.paste(nil)
        try await wait("not asked") { isAsking }
        select("Alpha", in: c)
        answer.yield(ConflictAnswer(.keepBoth))
        try await wait("not pasted") { self.names(c).contains("two copy.txt") }
        try await Task.sleep(for: .milliseconds(100))
        #expect(selected(c) == ["Alpha"])
        finish()
    }

    // MARK: Dropping

    /// Where an item's icon is, or empty space if there is no name.
    func place(_ name: String?, _ c: FolderWindowController) throws -> CGPoint {
        let window = try #require(c.window), view = c.content.focusView
        window.contentView?.layoutSubtreeIfNeeded()
        guard let name else { return view.convert(CGPoint(x: view.visibleRect.maxX - 30, y: view.visibleRect.maxY - 30), to: nil) }
        let item = try #require(c.tree.visibleNodes.compactMap(\.item).first { $0.name == name })
        let icon = try #require(c.iconFrame(for: item.url))
        return window.convertPoint(fromScreen: CGPoint(x: icon.midX, y: icon.midY))
    }
    static let everything: NSDragOperation = [.copy, .move, .generic, .link, .delete]
    func drag(_ urls: [URL], over name: String?, _ c: FolderWindowController, allowing mask: NSDragOperation = everything) throws -> FakeDrag {
        let board = Self.newPasteboard()
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        return FakeDrag(board, at: try place(name, c), mask, c.window)
    }
    func item(_ name: String) -> URL { folder.appendingPathComponent(name) }

    @Test(arguments: [ViewMode.icons, .list]) func droppingOnAFolderMovesIntoIt(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView, info = try drag([item("one.txt"), item("two.txt")], over: "Beta", c)
        #expect(view.draggingEntered(info) == .move)
        #expect(c.content.dropTarget?.lastPathComponent == "Beta")
        try await WindowTests.snapshot(c, "drop-item-\(mode)")
        #expect(view.prepareForDragOperation(info) && view.performDragOperation(info))
        #expect(c.content.dropTarget == nil)
        try await wait("not moved") { self.names(c) == ["Alpha", "Beta"] }
        #expect(try disk("Sample/Beta") == ["one.txt", "two.txt"])
        #expect(commands.undoTitle == "Undo Move")
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func droppingInAWindowPutsThingsInItsFolder(mode: ViewMode) async throws {
        let c = try await show(mode, beta, count: 0), view = c.content.focusView, container = find(FolderContainerView.self, in: c.window?.contentView)
        // Option allows only copying.
        let info = try drag([item("one.txt")], over: nil, c, allowing: .copy)
        #expect(view.draggingEntered(info) == .copy && container?.isDropTarget == true)
        try await WindowTests.snapshot(c, "drop-window-\(mode)")
        view.draggingExited(info)
        #expect(container?.isDropTarget == false)
        #expect(view.draggingEntered(info) == .copy && view.performDragOperation(info))
        #expect(container?.isDropTarget == false)
        try await wait("not selected") { self.selected(c) == ["one.txt"] }
        #expect(try disk().contains("one.txt"))
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func modifierKeysAndOtherAppsLimitWhatADropDoes(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView
        // Command leaves only "generic", which here means move.
        #expect(view.draggingEntered(try drag([item("one.txt")], over: "Beta", c, allowing: .generic)) == .generic)
        // An app that does not offer moving keeps its file.
        #expect(view.draggingEntered(try drag([item("one.txt")], over: "Beta", c, allowing: [.copy, .generic, .link])) == .copy)
        #expect(view.draggingEntered(try drag([item("one.txt")], over: "Beta", c, allowing: .link)) == [])
        // Already here, so there is nothing to do, except copy on request.
        #expect(view.draggingEntered(try drag([item("one.txt")], over: nil, c)) == [])
        #expect(view.draggingEntered(try drag([item("one.txt")], over: "two.txt", c)) == [])
        #expect(view.draggingEntered(try drag([item("one.txt")], over: nil, c, allowing: .copy)) == .copy)
        #expect(view.draggingEntered(try drag([item("Alpha")], over: "Alpha", c)) == [])
        #expect(!view.performDragOperation(try drag([item("one.txt")], over: nil, c)))
        #expect(!commands.isRunning)
        finish()
    }

    @Test func aPackageIsNotAFolderToDropIn() async throws {
        try FileManager.default.createDirectory(at: item("Thing.app/Contents"), withIntermediateDirectories: true)
        let c = try await show(.icons, count: 5), name = try #require(c.tree.root.items.first { $0.isPackage }).name
        #expect(c.content.focusView.draggingEntered(try drag([item("one.txt")], over: name, c)) == [])
        finish()
    }

    @Test func nothingIsDroppedInTheComputerItself() async throws {
        let c = FolderWindowController(folder: FolderPath.computer, state: FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320)),
                                       look: look, preferences: preferences, commands: commands)
        open.append(c)
        c.window?.orderFront(nil)
        try await wait("never loaded") { !c.tree.root.items.isEmpty }
        #expect(c.content.focusView.draggingEntered(try drag([item("one.txt")], over: nil, c)) == [])
        finish()
    }

    /// Mail, Photos and browsers promise files, and write them when they are dropped.
    @Test func promisedFilesAreReceived() async throws {
        try Data("old".utf8).write(to: beta.appendingPathComponent("photo"))
        let c = try await show(.icons, beta, count: 1)
        commands.ask = { _ in ConflictAnswer(.keepBoth) }
        let promise = FakePromise(names: ["photo", "note"])
        #expect(c.content.focusView.registeredDraggedTypes.contains(.fileURL))
        #expect(Set(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }).isSubset(of: c.content.focusView.registeredDraggedTypes))
        c.receive([promise], into: beta)
        try await wait("not received") { self.selected(c) == ["note", "photo copy"] }
        #expect(try disk("Sample/Beta") == ["note", "photo", "photo copy"])
        #expect(try String(contentsOf: beta.appendingPathComponent("photo"), encoding: .utf8) == "old")
        let inbox = try #require(promise.destination)
        try await wait("inbox left behind") { !FileManager.default.fileExists(atPath: inbox.path) }
        finish()
    }

    @Test func aBrokenPromiseIsExplained() async throws {
        let c = try await show(.icons, beta, count: 0)
        c.receive([FakePromise(names: ["photo"], fails: true)], into: beta)
        try await wait("not explained") { self.told == ["Some of the items could not be received."] }
        #expect(try disk("Sample/Beta").isEmpty)
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func draggingNearAnEdgeScrolls(mode: ViewMode) async throws {
        for i in 0..<80 { try Data().write(to: item("file \(i)")) }
        let c = try await show(mode, count: 84), view = c.content.focusView
        let info = try drag([item("one.txt")], over: nil, c, allowing: .copy)
        let before = view.visibleRect.minY
        info.draggingLocation = view.convert(CGPoint(x: 200, y: view.visibleRect.maxY - 3), to: nil)
        _ = view.draggingEntered(info)
        for _ in 0..<5 { _ = view.draggingUpdated(info) }
        #expect(view.visibleRect.minY > before)
        info.draggingLocation = view.convert(CGPoint(x: 200, y: view.visibleRect.minY + 3), to: nil)
        for _ in 0..<20 { _ = view.draggingUpdated(info) }
        #expect(view.visibleRect.minY == before)
        finish()
    }

    // MARK: Dragging from here

    @Test(arguments: [ViewMode.icons, .list]) func startingADragDoesNotRenameOrOpen(mode: ViewMode) async throws {
        let c = try await show(mode)
        c.content.renamer.clickDelay = 0.05
        var opened = 0
        c.onOpen = { _ in opened += 1 }
        select("one.txt", in: c)
        for count in [1, 2] {
            // A click is waiting when the drag starts, and tracking ends with the drag.
            c.content.renamer.nameClicked(item("one.txt"))
            try click("one.txt", count: count, whileTracking: { c.content.dragBegan([self.item("one.txt")]) }, c)
            // Checked each time, because the next click would cancel a rename.
            try await Task.sleep(for: .milliseconds(200))
            #expect(editor(c) == nil && opened == 0)
        }
        // The next click is a click again.
        try click("one.txt", c)
        try await wait("not renaming") { self.editor(c) != nil }
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func draggingToTheDocksTrashMovesThere(mode: ViewMode) async throws {
        let c = try await show(mode)
        c.content.dragBegan([item("one.txt")])
        c.content.dragEnded(.copy)
        #expect(!commands.isRunning)
        c.content.dragBegan([item("one.txt")])
        c.content.dragEnded(.delete)
        try await wait("not in the Trash") { self.names(c) == ["Alpha", "Beta", "two.txt"] }
        #expect(try disk("Trash").count == 1)
        finish()
    }

    @Test func draggedItemsAreFiles() async throws {
        let icons = try await show(.icons), list = try await show(.list)
        let collection = try #require(icons.content.focusView as? IconCollectionView), table = try #require(list.content.focusView as? ListOutlineView)
        let a = collection.delegate?.collectionView?(collection, pasteboardWriterForItemAt: IndexPath(item: 2, section: 0)) as? NSURL
        #expect(a as URL? == icons.tree.root.items[2].url)
        let b = table.dataSource?.outlineView?(table, pasteboardWriterForItem: table.item(atRow: 2)!) as? NSURL
        #expect(b as URL? == list.tree.root.items[2].url)
        // Dragging from beside a name chooses rows instead. Rows are made when they are laid out.
        list.window?.contentView?.layoutSubtreeIfNeeded()
        let row = table.rect(ofRow: 2)
        #expect(table.canDragRows(with: [2], at: CGPoint(x: 30, y: row.midY)))
        #expect(!table.canDragRows(with: [2], at: CGPoint(x: 205, y: row.midY)))
        #expect(!table.canDragRows(with: [2], at: CGPoint(x: 8, y: row.midY)))
        finish()
    }

    /// AppKit would drag the whole cell, whose empty space keeps the icon away from the pointer.
    @Test(arguments: [ViewMode.icons, .list]) func onlyTheIconAndNameAreDragged(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView, at = view.convert(try place("one.txt", c), from: nil)
        let cell = mode == .icons ? CGRect(x: at.x - 64, y: at.y - 20, width: 128, height: 64) : CGRect(x: 0, y: at.y - 9, width: 214, height: 19)
        let item = NSDraggingItem(pasteboardWriter: self.item("one.txt") as NSURL)
        item.setDraggingFrame(cell, contents: NSImage(size: cell.size))
        // AppKit hides icons just before it starts dragging them.
        if mode == .icons { view.hitTest(view.convert(at, to: view.superview))?.isHidden = true }
        (view as? IconCollectionView)?.trim([item])
        (view as? ListOutlineView)?.trim([item])
        let frame = item.draggingFrame
        #expect(cell.insetBy(dx: -1, dy: -1).contains(frame) && frame.contains(at))
        #expect(frame.width < 90 && frame.height < 52)
        let picture = try #require(item.imageComponents?.first)
        #expect(item.imageComponents?.count == 1 && picture.frame == CGRect(origin: .zero, size: frame.size))
        let image = try #require(picture.contents as? NSImage), data = try #require(image.tiffRepresentation)
        let pixels = try #require(NSBitmapImageRep(data: data))
        #expect(image.size == frame.size)
        /// How much of some rows has anything drawn in it.
        func drawn(_ rows: Range<Int>) -> Double {
            var count = 0
            for y in rows {
                for x in 0..<pixels.pixelsWide where (pixels.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { count += 1 }
            }
            return Double(count) / Double(rows.count * pixels.pixelsWide)
        }
        let height = pixels.pixelsHigh
        #expect(drawn(0..<height / 2) > 0.2 && drawn(height / 2..<height) > 0.2)
        finish()
    }

    // MARK: Spring-loaded folders

    func springApp(isHeld: @escaping () -> Bool) async throws -> (AppDelegate, FolderWindowController) {
        let app = app()
        preferences.springDelay = 0.1
        app.springs.isMouseDown = isHeld
        app.openFolder(folder)
        try await wait("never opened") { app.windows[self.folder.path]?.tree.root.phase == .loaded }
        let c = try #require(app.windows[folder.path])
        try await wait("not showing") { c.window?.isVisible == true }
        return (app, c)
    }

    @Test func holdingADragOverAFolderOpensItUntilTheDragEnds() async throws {
        var isHeld = true
        let (app, c) = try await springApp { isHeld }, view = c.content.focusView
        _ = view.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        #expect(app.windows.count == 1)
        try await wait("did not spring") { app.windows[self.beta.path]?.window?.isVisible == true }
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.count == 2)
        isHeld = false
        try await wait("left open") { app.windows.count == 1 }
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func theWindowThatTakesTheDropStaysOpen() async throws {
        var isHeld = true
        try FileManager.default.createDirectory(at: item("Beta/Inside"), withIntermediateDirectories: true)
        let (app, c) = try await springApp { isHeld }
        let inside = item("Beta/Inside")
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        try await wait("did not spring") { app.windows[self.beta.path].map(self.names) == ["Inside"] && app.windows[self.beta.path]?.window?.isVisible == true }
        let middle = try #require(app.windows[beta.path])
        _ = middle.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Inside", middle))
        try await wait("did not spring again") { app.windows[inside.path]?.tree.root.phase == .loaded && app.windows[inside.path]?.window?.isVisible == true }
        let last = try #require(app.windows[inside.path]), info = try drag([item("one.txt")], over: nil, last)
        #expect(last.content.focusView.draggingEntered(info) == .move && last.content.focusView.performDragOperation(info))
        isHeld = false
        try await wait("middle left open") { app.windows[self.beta.path] == nil }
        try await wait("not moved") { self.names(last) == ["one.txt"] }
        #expect(app.windows.keys.sorted() == [folder.path, inside.path].sorted())
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func goingBackClosesWhatSprangOpen() async throws {
        let (app, c) = try await springApp { true }
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        try await wait("did not spring") { app.windows[self.beta.path]?.window?.isVisible == true }
        let sprung = try #require(app.windows[beta.path])
        _ = sprung.content.focusView.draggingEntered(try drag([item("one.txt")], over: nil, sprung))
        #expect(app.windows.count == 2)
        // Crossing a window on the way to another is not going back.
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: nil, c))
        _ = sprung.content.focusView.draggingEntered(try drag([item("one.txt")], over: nil, sprung))
        try await Task.sleep(for: .milliseconds(600))
        #expect(app.windows.count == 2)
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: nil, c))
        try await wait("left open") { app.windows.count == 1 }
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func windowsAlreadyOpenAreLeftOpen() async throws {
        var isHeld = true
        let (app, c) = try await springApp { isHeld }
        app.openFolder(beta)
        try await wait("never opened") { app.windows[self.beta.path]?.window?.isVisible == true }
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        try await Task.sleep(for: .milliseconds(300))
        isHeld = false
        try await Task.sleep(for: .milliseconds(700))
        #expect(app.windows.count == 2)
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func foldersSpringOnlyWhenHeldLongEnoughAndTurnedOn() async throws {
        let c = try await show(.icons), view = c.content.focusView
        var sprung: [String] = []
        c.onSpring = { sprung.append($0.lastPathComponent) }
        preferences.springDelay = 0.1
        _ = view.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        _ = view.draggingUpdated(try drag([item("one.txt")], over: nil, c))
        try await Task.sleep(for: .milliseconds(250))
        #expect(sprung.isEmpty)
        let info = try drag([item("one.txt")], over: "Beta", c)
        _ = view.draggingEntered(info)
        view.draggingExited(info)
        try await Task.sleep(for: .milliseconds(250))
        #expect(sprung.isEmpty)
        // A folder cannot go inside itself, so there is no use opening it.
        _ = view.draggingEntered(try drag([item("Beta")], over: "Beta", c))
        try await Task.sleep(for: .milliseconds(250))
        #expect(sprung.isEmpty)
        preferences.springsFolders = false
        _ = view.draggingEntered(info)
        try await Task.sleep(for: .milliseconds(250))
        #expect(sprung.isEmpty)
        view.draggingExited(info)
        preferences.springsFolders = true
        // The setting reloads the icons.
        c.window?.contentView?.layoutSubtreeIfNeeded()
        _ = view.draggingEntered(info)
        try await wait("did not spring") { sprung == ["Beta"] }
        finish()
    }

    @Test func newWindowsCanShowTheComputer() throws {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!, first = Preferences(defaults: defaults)
        let pane = GeneralSettings(first)
        _ = pane.view
        pane.refresh()
        #expect((pane.folder.selectedItem?.representedObject as? URL)?.path == URL.homeDirectory.path)
        let index = try #require(pane.folder.itemArray.firstIndex { $0.title == FolderPath.computer.displayName })
        pane.folder.selectItem(at: index)
        pane.folder.sendAction(pane.folder.action, to: pane.folder.target)
        let second = Preferences(defaults: defaults), again = GeneralSettings(second)
        #expect(FolderPath.isComputer(second.newWindowFolder))
        _ = again.view
        again.refresh()
        #expect(again.folder.indexOfSelectedItem == index && again.folder.itemArray.filter { $0.title == pane.folder.itemArray[index].title }.count == 1)
    }

    @Test func springSettingsAreRemembered() {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!, first = Preferences(defaults: defaults)
        #expect(first.springsFolders && first.springDelay == 0.7)
        let pane = GeneralSettings(first)
        _ = pane.view
        #expect(pane.springs.state == .on && pane.springDelay.isEnabled)
        pane.springDelay.doubleValue = 1.5
        pane.springDelay.sendAction(pane.springDelay.action, to: pane.springDelay.target)
        pane.springs.state = .off
        pane.springs.sendAction(pane.springs.action, to: pane.springs.target)
        #expect(!pane.springDelay.isEnabled)
        let second = Preferences(defaults: defaults)
        #expect(!second.springsFolders && second.springDelay == 1.5)
    }
}

/// What AppKit tells a view about a drag.
@MainActor final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation
    let draggingDestinationWindow: NSWindow?
    let draggingSequenceNumber: Int
    @MainActor private static var count = 0

    init(_ board: NSPasteboard, at point: CGPoint, _ mask: NSDragOperation, _ window: NSWindow?) {
        Self.count += 1
        (draggingPasteboard, draggingLocation, draggingSourceOperationMask, draggingDestinationWindow, draggingSequenceNumber) = (board, point, mask, window, Self.count)
    }

    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to point: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

/// Another app's promise to write files where it is told.
final class FakePromise: NSFilePromiseReceiver {
    private var names: [String] = []
    private var fails = false
    private(set) var destination: URL?

    convenience init(names: [String], fails: Bool = false) {
        self.init()
        self.names = names
        self.fails = fails
    }

    override var fileTypes: [String] { names.map { _ in "public.data" } }
    override func receivePromisedFiles(atDestination folder: URL, options: [AnyHashable: Any] = [:], operationQueue: OperationQueue, reader: @escaping (URL, (any Error)?) -> Void) {
        destination = folder
        nonisolated(unsafe) let reader = reader
        for name in names {
            let url = folder.appendingPathComponent(name), fails = fails
            operationQueue.addOperation {
                if !fails { try? Data("new".utf8).write(to: url) }
                reader(url, fails ? CocoaError(.fileWriteUnknown) : nil)
            }
        }
    }
}
