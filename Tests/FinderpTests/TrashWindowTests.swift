import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// The Trash window and Empty Trash, with a pretend Trash and a pretend Finder.
extension WindowTests.FileCommandTests {
    func inTrash(_ name: String) -> URL { trash.appendingPathComponent(name) }
    func fill() throws {
        try FileManager.default.createDirectory(at: inTrash("Old"), withIntermediateDirectories: true)
        for name in ["junk.txt", "Old/inner"] { try Data("text".utf8).write(to: inTrash(name)) }
    }
    /// Commands whose Finder empties the pretend Trash, or fails.
    func emptying(_ error: EmptyTrashError? = nil, onEmpty: @escaping @Sendable () async -> Void = {}) -> FileCommands {
        let commands = Self.commands(trash: trash, emptier: TrashEmptier { [trash] in
            await onEmpty()
            if let error { throw error }
            for name in try FileManager.default.contentsOfDirectory(atPath: trash.path) { try FileManager.default.removeItem(at: trash.appendingPathComponent(name)) }
        })
        commands.tell = { [weak self] message, _ in self?.told.append(message) }
        commands.confirm = { message, _, _ in Issue.record("asked: \(message)"); return false }
        return commands
    }
    func titles(_ menu: NSMenu) -> [String] { menu.items.filter { !$0.isSeparatorItem && !$0.isAlternate }.map(\.title) }

    // MARK: The window

    @Test(arguments: [ViewMode.icons, .list]) func theTrashWindowOffersOnlyWhatMakesSense(mode: ViewMode) async throws {
        try fill()
        let board = usePasteboard()
        board.writeFiles([item("one.txt")])
        let c = try await show(mode, trash, count: 2)
        #expect(c.window?.title == "Trash" && c.pathMenu().items.first?.title == "Trash")
        select("junk.txt", in: c)
        #expect(titles(c.contextMenu(onItems: true)) == ["Open", "Open With", "Get Info", "Quick Look", "Copy"])
        #expect(titles(c.contextMenu(onItems: false)) == ["Empty Trash…", "View", "Get Info"])
        typealias F = FolderWindowController
        for action in [#selector(F.newFolder(_:)), #selector(F.paste(_:)), #selector(F.moveHere(_:)), #selector(F.renameSelection(_:)), #selector(F.duplicateSelection(_:)),
                       #selector(F.makeAlias(_:)), #selector(F.moveToTrash(_:)), #selector(F.setLabel(_:))] { #expect(!isEnabled(action, c), "\(action)") }
        #expect(isEnabled(#selector(F.copy(_:)), c) && isEnabled(#selector(F.emptyTrash(_:)), c))
        // A folder in the Trash is the same, but is not where to empty it.
        let inside = try await show(mode, inTrash("Old"), count: 1)
        #expect(inside.window?.title == "Old" && !isEnabled(#selector(F.newFolder(_:)), inside) && !isEnabled(#selector(F.paste(_:)), inside))
        #expect(titles(inside.contextMenu(onItems: false)) == ["View", "Get Info"])
        finish()
    }

    @Test func theTrashIconShowsWhetherItIsEmpty() async throws {
        // Finder's own notes are not something anyone deleted.
        try Data().write(to: inTrash(".DS_Store"))
        preferences.showsHiddenFiles = true
        let c = try await show(.icons, trash, count: 1)
        #expect(c.titleIconKind(of: trash) == .trash(isFull: false))
        let before = c.window as? ClassicWindow, empty = before?.titleIcon
        try fill()
        c.refresh(nil)
        try await wait("still empty") { c.titleIconKind(of: self.trash) == .trash(isFull: true) }
        try await wait("same picture") { before?.titleIcon !== empty }
        // Anything in the Trash means it is not empty.
        let inside = try await show(.icons, inTrash("Old"), count: 1)
        #expect(inside.titleIconKind(of: trash) == .trash(isFull: true) && inside.titleIconKind(of: inTrash("Old")) == .folder)
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func droppingOnTheTrashWindowIsMoveToTrash(mode: ViewMode) async throws {
        try fill()
        let c = try await show(mode, trash, count: 2), view = c.content.focusView
        for target in [nil, "Old"] {
            let name = target == nil ? "one.txt" : "two.txt", info = try drag([item(name)], over: target, c)
            #expect(view.draggingEntered(info) == .move)
            #expect(view.performDragOperation(info))
            try await wait("still there") { (try? self.disk().contains(name)) == false && !self.commands.isRunning }
            #expect(commands.undoTitle == "Undo Move to Trash")
        }
        #expect(try disk("Trash").count == 4 && disk("Trash/Old") == ["inner"])
        try await wait("not shown") { self.names(c).count == 4 }
        await commands.undo()
        #expect(try disk().contains("two.txt"))
        finish()
    }

    @Test func dropsTheTrashWindowRefuses() async throws {
        try fill()
        let c = try await show(.icons, trash, count: 2), view = c.content.focusView
        // Copying to the Trash, things already in it, and the folder it is in.
        #expect(view.draggingEntered(try drag([item("one.txt")], over: nil, c, allowing: .copy)) == [])
        #expect(view.draggingEntered(try drag([inTrash("junk.txt")], over: "Old", c)) == [])
        #expect(view.draggingEntered(try drag([item("one.txt"), inTrash("junk.txt")], over: nil, c)) == [])
        #expect(view.draggingEntered(try drag([base], over: nil, c)) == [])
        finish()
    }

    @Test func draggingOutOfTheTrashPutsThingsBack() async throws {
        try fill()
        let c = try await show(.icons), t = try await show(.list, trash, count: 2)
        let info = try drag([inTrash("junk.txt")], over: "Beta", c)
        #expect(c.content.focusView.draggingEntered(info) == .move && c.content.focusView.performDragOperation(info))
        try await wait("not moved") { (try? self.disk("Sample/Beta")) == ["junk.txt"] }
        try await wait("still shown") { self.names(t) == ["Old"] }
        // Dragging from here to the Trash in the Dock changes nothing.
        t.content.dragBegan([inTrash("Old")])
        t.content.dragEnded(.delete)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try disk("Trash") == ["Old"])
        finish()
    }

    /// Showing hidden files puts the Trash itself in a list, where it looks like any folder.
    @Test func theTrashItselfCannotBeChanged() async throws {
        try fill()
        let c = try await show(.list, base, count: 2)
        select("Trash", in: c)
        #expect(!isEnabled(#selector(FolderWindowController.moveToTrash(_:)), c) && !isEnabled(#selector(FolderWindowController.renameSelection(_:)), c))
        select("Sample", in: c)
        #expect(isEnabled(#selector(FolderWindowController.moveToTrash(_:)), c))
        finish()
    }

    // MARK: Emptying

    @Test func emptyingAsksFirstAndNamesTheNumber() async throws {
        try fill()
        let commands = emptying()
        var asked: [String] = []
        commands.confirm = { message, info, button in asked += [message, info, button]; return false }
        await commands.emptyTrash()
        #expect(asked == ["The 2 items in the Trash will be deleted permanently.", "You can’t undo this.", "Empty Trash"])
        #expect(try disk("Trash") == ["Old", "junk.txt"] && commands.canEmptyTrash)
        commands.confirm = { _, _, _ in true }
        await commands.emptyTrash()
        #expect(try disk("Trash").isEmpty && told.isEmpty)
    }

    @Test func anEmptyTrashNeedsNoEmptying() async throws {
        await emptying(onEmpty: { Issue.record("emptied") }).emptyTrash()
        #expect(told == ["The Trash is already empty."])
    }

    /// Hidden files are deleted too, so they must not go unmentioned.
    @Test func hiddenFilesInTheTrashCount() async throws {
        for name in [".DS_Store", ".hidden"] { try Data().write(to: inTrash(name)) }
        let commands = emptying()
        var asked = ""
        commands.confirm = { message, _, _ in asked = message; return false }
        await commands.emptyTrash()
        #expect(asked == "The item in the Trash will be deleted permanently.")
    }

    /// Without Full Disk Access, Finder can still empty it.
    @Test func emptyingWorksWhenTheTrashCannotBeRead() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: trash.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: trash.path) }
        let commands = emptying()
        var asked = ""
        commands.confirm = { message, _, _ in asked = message; return false }
        await commands.emptyTrash()
        #expect(asked == "Everything in the Trash will be deleted permanently.")
    }

    @Test func emptyingForgetsOnlyTheUndosThatNeedTheTrash() async throws {
        let commands = emptying()
        commands.confirm = { _, _, _ in true }
        await commands.run(.rename(item("one.txt"), to: "uno.txt"))
        await commands.run(.trash([item("two.txt")]))
        #expect(commands.undoTitle == "Undo Move to Trash")
        await commands.emptyTrash()
        #expect(commands.undoTitle == "Undo Rename" && commands.canUndo)
    }

    @Test func nothingElseCanBeUndoneOrEmptiedMeanwhile() async throws {
        try fill()
        let (stream, go) = AsyncStream<Void>.makeStream()
        let commands = emptying(onEmpty: { for await _ in stream { break } })
        commands.confirm = { _, _, _ in true }
        await commands.run(.rename(item("one.txt"), to: "uno.txt"))
        let task = Task { await commands.emptyTrash() }
        try await wait("never began") { !commands.canEmptyTrash }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!commands.canUndo && !commands.canEmptyTrash)
        go.yield()
        await task.value
        #expect(commands.canUndo && commands.canEmptyTrash)
    }

    @Test func theTrashIsNotEmptiedDuringAnotherOperation() async throws {
        try fill()
        let hold = DispatchSemaphore(value: 0)
        let commands = FileCommands(queue: FileOperationQueue(trash: TrashCan(move: { _ in hold.wait(); return nil }, exists: { _ in true })),
                                    trash: TrashPlace(folder: trash, others: { [] }), emptier: TrashEmptier { Issue.record("emptied") })
        commands.confirm = { _, _, _ in true }
        let slow = Task { await commands.run(.trash([item("one.txt")])) }
        try await wait("never began") { commands.isRunning }
        #expect(!commands.canEmptyTrash)
        await commands.emptyTrash()
        hold.signal()
        _ = await slow.value
        #expect(try disk("Trash") == ["Old", "junk.txt"])
    }

    nonisolated static let refusals: [(EmptyTrashError, String?, String?)] = [
        (.notAllowed, "Finderp isn’t allowed to ask Finder to empty the Trash.", "Undo Move to Trash"),
        (.cancelled, nil, "Undo Move to Trash"),
        // Some of it may be gone, so putting things back could go wrong.
        (.failed("Reason"), "Finder could not empty the Trash.", nil),
    ]
    @Test(arguments: refusals) func whenFinderDoesNotEmptyIt(error: EmptyTrashError, message: String?, undo: String?) async throws {
        let commands = emptying(error)
        commands.confirm = { _, _, _ in true }
        await commands.run(.trash([item("two.txt")]))
        await commands.emptyTrash()
        #expect(told == [message].compactMap { $0 } && commands.undoTitle == undo && commands.canEmptyTrash)
    }

    @Test func windowsOnEmptiedFoldersClose() async throws {
        try fill()
        let commands = emptying()
        commands.confirm = { _, _, _ in true }
        let app = AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences)
        for url in [trash, inTrash("Old"), folder] { app.openFolder(url) }
        try await wait("never opened") { app.windows.count == 3 && app.windows.values.allSatisfy { $0.tree.root.phase == .loaded } }
        await commands.emptyTrash()
        #expect(app.windows.keys.sorted() == [folder.path, trash.path])
        try await wait("still shown") { app.windows[self.trash.path]?.tree.root.items.isEmpty == true }
        app.windows.values.forEach { $0.window?.close() }
    }

    // MARK: Asking Finder

    /// The codes are the ones Finder lists in its scripting dictionary.
    @Test func finderIsAskedToEmptyTheTrash() throws {
        let event = TrashEmptier.event()
        #expect(event.eventClass == 0x666E_6472 && event.eventID == 0x656D_7074)
        let address = try #require(event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr)))
        #expect(String(decoding: address.data, as: UTF8.self) == "com.apple.finder")
        let dictionary = try String(contentsOfFile: "/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.sdef", encoding: .utf8)
        #expect(dictionary.contains("<command name=\"empty\" code=\"fndrempt\""))
    }

    @Test func whatFindersAnswersMean() {
        #expect(EmptyTrashError(code: 0, reason: nil) == nil)
        #expect(EmptyTrashError(code: -128, reason: nil) == .cancelled)
        #expect(EmptyTrashError(code: -1743, reason: nil) == .notAllowed)
        #expect(EmptyTrashError(code: -50, reason: "Busy") == .failed("Busy"))
        #expect(EmptyTrashError(code: -50, reason: nil) == .failed("Finder reported error -50."))
    }

    /// Anything not given Finder on purpose, such as a test, cannot empty the real Trash.
    @Test func onlyTheAppItselfIsGivenFinder() async {
        await #expect(throws: EmptyTrashError.self) { try await TrashEmptier.none.empty() }
        let commands = FileCommands(queue: FileOperationQueue(), trash: TrashPlace(folder: trash.appendingPathComponent("gone"), others: { [] }))
        commands.confirm = { _, _, _ in true }
        commands.tell = { [weak self] message, _ in self?.told.append(message) }
        await commands.emptyTrash()
        #expect(told == ["Finder could not empty the Trash."])
    }

    @Test func trashCommandsAreInTheMenuBar() throws {
        let items = MainMenu.build().items.flatMap { $0.submenu?.items ?? [] }
        let empty = try #require(items.first { $0.title == "Empty Trash…" }), go = try #require(items.first { $0.title == "Trash" })
        #expect(empty.keyEquivalent == "\u{8}" && empty.keyEquivalentModifierMask == [.command, .shift] && empty.menu?.title == "File")
        #expect(go.menu?.title == "Go" && go.representedObject as? URL == TrashPlace.system.folder)
    }
}
