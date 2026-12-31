import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore
import FinderpSkin

/// Uses real windows, and changes real files, but only in a temporary folder
/// that has a Trash of its own.
extension WindowTests { @MainActor @Suite(.serialized) final class FileCommandTests {
    let base: URL, folder: URL, trash: URL
    let look = SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    let preferences = Preferences(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    let commands: FileCommands
    var told: [String] = []
    var open: [NSWindowController] = []

    init() throws {
        _ = NSApplication.shared
        if NSApp.windowsMenu == nil { NSApp.mainMenu = MainMenu.build() }
        base = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        folder = base.appendingPathComponent("Sample")
        trash = base.appendingPathComponent("Trash")
        for name in ["Sample/Alpha", "Sample/Beta", "Trash"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["one.txt", "two.txt", "Alpha/inner"] { try Data("text".utf8).write(to: folder.appendingPathComponent(name)) }
        commands = Self.commands(trash: trash)
        commands.tell = { [weak self] message, _ in self?.told.append(message) }
        commands.confirm = { message, _, _ in Issue.record("asked: \(message)"); return false }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    static func commands(trash: URL?, emptier: TrashEmptier = .none, ejector: DiskEjector = .none) -> FileCommands {
        FileCommands(queue: FileOperationQueue(trash: TrashCan(
            move: { url in
                guard let trash else { throw CocoaError(.featureUnsupported) }
                let new = trash.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: new)
                return new
            },
            exists: { _ in trash != nil })), trash: trash.map { TrashPlace(folder: $0, others: { [] }) } ?? .system, emptier: emptier, ejector: ejector)
    }

    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }
    func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }
    func status(_ c: FolderWindowController) -> FolderContainerView.Status? { find(FolderContainerView.self, in: c.window?.contentView)?.status }

    func show(_ mode: ViewMode, _ url: URL? = nil, count: Int = 4) async throws -> FolderWindowController {
        let state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode)
        let c = FolderWindowController(folder: url ?? folder, state: state, look: look, preferences: preferences, commands: commands)
        open.append(c)
        c.window?.orderFront(nil)
        try await wait("folder never loaded") { self.status(c) == .items(count) }
        return c
    }
    func finish() { open.forEach { $0.window?.close() } }

    func select(_ names: String..., in c: FolderWindowController) { c.content.selectedURLs = Set(c.tree.visibleNodes.compactMap(\.item).filter { names.contains($0.name) }.map(\.url)) }
    func selected(_ c: FolderWindowController) -> [String] { c.content.selectedURLs.map(\.lastPathComponent).sorted() }
    func names(_ c: FolderWindowController) -> [String] { c.tree.root.items.map(\.url.lastPathComponent).sorted() }
    func disk(_ path: String = "Sample") throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent(path).path).sorted() }
    func editor(_ c: FolderWindowController) -> NameEditor? { find(NameEditor.self, in: c.window?.contentView) }
    func editing(_ c: FolderWindowController) throws -> NSTextView { try #require(c.window?.firstResponder as? NSTextView) }
    func isEnabled(_ action: Selector, _ c: FolderWindowController) -> Bool { c.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
    func key(_ text: String, _ modifiers: NSEvent.ModifierFlags = [], code: UInt16 = 0, _ c: FolderWindowController) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: c.window!.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    // MARK: Commands

    @Test(arguments: [ViewMode.icons, .list]) func aNewFolderIsSelectedAndReadyToName(mode: ViewMode) async throws {
        let c = try await show(mode)
        c.newFolder(nil)
        try await wait("no editor") { self.editor(c) != nil }
        #expect(selected(c) == ["untitled folder"])
        let text = try editing(c)
        #expect(text.string == "untitled folder" && text.selectedRange().length == 15)
        text.insertText("Gamma", replacementRange: text.selectedRange())
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await wait("not renamed") { self.names(c).contains("Gamma") }
        #expect(try disk() == ["Alpha", "Beta", "Gamma", "one.txt", "two.txt"])
        try await wait("not selected") { self.selected(c) == ["Gamma"] }
        #expect(c.window?.firstResponder === c.content.focusView)
        finish()
    }

    @Test func duplicatesAndAliasesAreSelected() async throws {
        let c = try await show(.icons)
        select("one.txt", "two.txt", in: c)
        c.duplicateSelection(nil)
        try await wait("not selected") { self.selected(c) == ["one copy.txt", "two copy.txt"] }
        select("Alpha", in: c)
        c.makeAlias(nil)
        try await wait("not selected") { self.selected(c) == ["Alpha alias"] }
        #expect(told.isEmpty)
        finish()
    }

    @Test func trashUndoAndRedo() async throws {
        let c = try await show(.list)
        select("one.txt", "Beta", in: c)
        c.moveToTrash(nil)
        try await wait("still listed") { self.names(c) == ["Alpha", "two.txt"] && self.commands.canUndo }
        #expect(try disk("Trash").count == 2)
        #expect(commands.undoTitle == "Undo Move to Trash" && commands.redoTitle == nil)
        c.undoFiles()
        try await wait("not put back") { self.selected(c) == ["Beta", "one.txt"] && self.commands.canRedo }
        #expect(commands.undoTitle == nil && commands.redoTitle == "Redo Move to Trash")
        c.redoFiles()
        try await wait("still listed") { self.names(c) == ["Alpha", "two.txt"] && self.commands.canUndo }
        #expect(commands.undoTitle == "Undo Move to Trash" && commands.redoTitle == nil)
        finish()
    }

    @Test func somethingNewForgetsRedo() async throws {
        _ = await commands.run(.newFolder(in: folder))
        _ = await commands.undo()
        #expect(commands.redoTitle == "Redo New Folder")
        _ = await commands.run(.duplicate([folder.appendingPathComponent("one.txt")]))
        #expect(commands.redoTitle == nil && commands.undoTitle == "Undo Duplicate")
    }

    @Test func undoWaitsForNothingElseToBeRunning() async throws {
        let hold = DispatchSemaphore(value: 0)
        let commands = FileCommands(queue: FileOperationQueue(trash: TrashCan(move: { _ in hold.wait(); return nil }, exists: { _ in true })))
        _ = await commands.run(.newFolder(in: folder))
        #expect(commands.canUndo)
        let slow = Task { await commands.run(.trash([folder.appendingPathComponent("one.txt")])) }
        try await wait("never started") { commands.isRunning }
        #expect(!commands.canUndo)
        #expect(await commands.undo() == nil)
        // Quitting waits too.
        var finished = false
        let quitting = Task { await commands.finish(); finished = true }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!finished)
        hold.signal()
        _ = await slow.value
        await quitting.value
        #expect(commands.canUndo)
    }

    @Test(arguments: [true, false]) func deletingForGoodIsAskedFirst(agree: Bool) async throws {
        let commands = Self.commands(trash: nil)
        var asked: [String] = []
        commands.confirm = { message, _, _ in asked.append(message); return agree }
        commands.tell = { message, _ in Issue.record("\(message)") }
        _ = await commands.run(.trash([folder.appendingPathComponent("one.txt")]))
        #expect(asked == ["“one.txt” will be deleted immediately."])
        #expect(try disk().contains("one.txt") == !agree)
        #expect(commands.undoTitle == nil)
    }

    @Test func failuresAreExplained() async throws {
        _ = await commands.run(.trash([folder.appendingPathComponent("gone")]))
        #expect(told == ["“gone” can’t be found. It may have been moved or deleted."])
        _ = await commands.run(.trash(["gone", "lost"].map(folder.appendingPathComponent)))
        #expect(told.last == "2 items could not be moved to the Trash.")
    }

    // MARK: Renaming

    @Test(arguments: [ViewMode.icons, .list]) func renamingSelectsTheNameWithoutItsExtension(mode: ViewMode) async throws {
        let c = try await show(mode)
        select("one.txt", in: c)
        c.renameSelection(nil)
        let text = try editing(c)
        #expect(text.string == "one.txt" && text.selectedRange() == NSRange(location: 0, length: 3))
        try await WindowTests.snapshot(c, "renaming-\(mode)")
        text.insertText("three", replacementRange: text.selectedRange())
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await wait("not renamed") { self.selected(c) == ["three.txt"] }
        #expect(try disk() == ["Alpha", "Beta", "three.txt", "two.txt"])
        #expect(editor(c) == nil)
        finish()
    }

    @Test func escapeKeepsTheOldName() async throws {
        let c = try await show(.icons)
        select("one.txt", in: c)
        c.renameSelection(nil)
        let text = try editing(c)
        text.insertText("three", replacementRange: text.selectedRange())
        text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        try await wait("editor left") { self.editor(c) == nil }
        #expect(c.window?.firstResponder === c.content.focusView)
        #expect(!commands.isRunning && commands.undoTitle == nil)
        #expect(try disk().contains("one.txt"))
        finish()
    }

    @Test func clickingElsewhereKeepsWhatWasTyped() async throws {
        let c = try await show(.list)
        select("one.txt", in: c)
        c.renameSelection(nil)
        let text = try editing(c)
        text.insertText("three", replacementRange: text.selectedRange())
        c.window?.makeFirstResponder(c.content.focusView)
        try await wait("not renamed") { self.names(c).contains("three.txt") }
        try await wait("editor left") { self.editor(c) == nil }
        finish()
    }

    @Test func aNameInUseIsExplainedAndCanBeCorrected() async throws {
        let c = try await show(.icons)
        select("one.txt", in: c)
        c.renameSelection(nil)
        var text = try editing(c)
        text.insertText("two", replacementRange: text.selectedRange())
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await wait("no explanation") { !self.told.isEmpty }
        try await wait("not editing again") { self.editor(c) != nil }
        #expect(told == ["There is already an item named “two.txt” here."])
        text = try editing(c)
        #expect(text.string == "two.txt")
        text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(try disk() == ["Alpha", "Beta", "one.txt", "two.txt"])
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func aRefreshDoesNotDisturbRenaming(mode: ViewMode) async throws {
        let c = try await show(mode)
        select("one.txt", in: c)
        c.renameSelection(nil)
        let text = try editing(c), before = try #require(editor(c)).frame
        text.insertText("half", replacementRange: text.selectedRange())
        try Data().write(to: folder.appendingPathComponent("a new one"))
        try await wait("change not noticed") { self.names(c).contains("a new one") }
        try await wait("left behind") { self.editor(c)?.frame.origin != before.origin }
        #expect(try editing(c).string == "half.txt")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("one.txt"))
        try await wait("still editing") { self.editor(c) == nil }
        finish()
    }

    @Test func hiddenExtensionsAreShownWhileRenaming() async throws {
        var file = folder.appendingPathComponent("one.txt"), values = URLResourceValues()
        values.hasHiddenExtension = true
        try file.setResourceValues(values)
        let c = try await show(.icons)
        try await wait("extension showing") { c.tree.root.items.contains { $0.name == "one" } }
        select("one", in: c)
        c.renameSelection(nil)
        #expect(try editing(c).string == "one.txt")
        finish()
    }

    /// The shortcuts belong to the text while a name is being edited.
    @Test(arguments: [ViewMode.icons, .list]) func shortcutsActOnTheTextWhileRenaming(mode: ViewMode) async throws {
        let c = try await show(mode)
        _ = await commands.run(.duplicate([folder.appendingPathComponent("two.txt")]))
        try await wait("no copy") { self.names(c).count == 5 }
        select("one.txt", in: c)
        c.renameSelection(nil)
        for action in [#selector(FolderWindowController.moveToTrash(_:)), #selector(FolderWindowController.renameSelection(_:)),
                       #selector(FolderWindowController.duplicateSelection(_:)), #selector(FolderWindowController.newFolder(_:))] {
            #expect(!isEnabled(action, c))
        }
        let window = try #require(c.window as? ClassicWindow), text = try editing(c)
        text.insertText("three", replacementRange: text.selectedRange())
        window.undo(nil)
        #expect(text.string == "one.txt")
        window.redo(nil)
        #expect(text.string == "three.txt")
        text.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(window.performKeyEquivalent(with: try key("\u{7F}", .command, code: 51, c)))
        #expect(text.string == ".txt")
        #expect(window.performKeyEquivalent(with: try key(" ", code: 49, c)))
        #expect(text.string == " .txt")
        #expect(window.performKeyEquivalent(with: try key("\r", code: 36, c)))
        try await wait("Return did not finish") { self.editor(c) == nil }
        try await wait("not renamed") { self.names(c).contains(" .txt") }
        #expect(try disk() == [" .txt", "Alpha", "Beta", "two copy.txt", "two.txt"])
        finish()
    }

    @Test func undoInTheWindowReversesFileChanges() async throws {
        let c = try await show(.icons), window = try #require(c.window as? ClassicWindow)
        let undo = NSMenuItem(title: "", action: #selector(ClassicWindow.undo(_:)), keyEquivalent: "")
        #expect(!window.validateMenuItem(undo) && undo.title == "Undo")
        select("one.txt", in: c)
        c.duplicateSelection(nil)
        try await wait("not duplicated") { self.names(c).count == 5 && !self.commands.isRunning }
        #expect(window.validateMenuItem(undo) && undo.title == "Undo Duplicate")
        window.undo(nil)
        try await wait("not undone") { self.names(c).count == 4 }
        finish()
    }

    // MARK: Clicking a name

    /// Clicks an item on its icon or its name. AppKit's own tracking would stop
    /// the run loop the tests are in, so this selects the item in its place.
    func click(_ name: String, onName: Bool = true, count: Int = 1, with modifiers: NSEvent.ModifierFlags = [], isFirst: Bool = false,
               whileTracking: (() -> Void)? = nil, _ c: FolderWindowController) throws {
        let window = try #require(c.window), view = c.content.focusView
        window.contentView?.layoutSubtreeIfNeeded()
        let icon = try #require(c.iconFrame(for: folder.appendingPathComponent(name)))
        let point = !onName ? CGPoint(x: icon.midX, y: icon.midY)
            : view is IconCollectionView ? CGPoint(x: icon.midX, y: icon.minY - 6) : CGPoint(x: icon.maxX + 10, y: icon.midY)
        let track: (NSEvent) -> Void = { _ in self.select(name, in: c); whileTracking?() }
        (view as? IconCollectionView)?.track = track
        (view as? ListOutlineView)?.track = track
        let event = try mouse(.leftMouseDown, at: window.convertPoint(fromScreen: point), count: count, with: modifiers, c)
        if isFirst { _ = view.acceptsFirstMouse(for: event) }
        view.mouseDown(with: event)
    }
    func mouse(_ type: NSEvent.EventType, at point: CGPoint = .zero, count: Int = 1, with modifiers: NSEvent.ModifierFlags = [], _ c: FolderWindowController) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: c.window!.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1))
    }

    @Test(arguments: [ViewMode.icons, .list]) func clickingTheNameOfASelectedItemRenamesIt(mode: ViewMode) async throws {
        let c = try await show(mode)
        c.content.renamer.clickDelay = 0.05
        // The first click only selects.
        try click("one.txt", c)
        #expect(selected(c) == ["one.txt"])
        try await Task.sleep(for: .milliseconds(200))
        #expect(editor(c) == nil)
        try click("one.txt", c)
        #expect(editor(c) == nil)
        try await wait("not renaming") { self.editor(c) != nil }
        #expect(try editing(c).string == "one.txt")
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func otherClicksDoNotRename(mode: ViewMode) async throws {
        let c = try await show(mode)
        c.content.renamer.clickDelay = 0.05
        func expectNothing(_ what: Comment) async throws {
            try await Task.sleep(for: .milliseconds(200))
            #expect(editor(c) == nil, what)
        }
        select("one.txt", in: c)
        try click("one.txt", onName: false, c)
        try await expectNothing("on the icon")
        try click("one.txt", with: .command, c)
        try await expectNothing("with Command")
        select("one.txt", "two.txt", in: c)
        try click("one.txt", c)
        try await expectNothing("one of several")
        select("one.txt", in: c)
        try click("one.txt", c)
        try click("one.txt", count: 2, c)
        try await expectNothing("double click")
        finish()
    }

    /// AppKit asks this only about a click on a window behind others.
    @Test func bringingTheWindowForwardDoesNotRename() async throws {
        let c = try await show(.list)
        c.content.renamer.clickDelay = 0.05
        select("one.txt", in: c)
        try click("one.txt", isFirst: true, c)
        try await Task.sleep(for: .milliseconds(200))
        #expect(editor(c) == nil)
        try click("one.txt", c)
        try await wait("not renaming") { self.editor(c) != nil }
        finish()
    }

    @Test func lettingGoElsewhereIsADrag() async throws {
        let c = try await show(.icons), down = try mouse(.leftMouseDown, at: CGPoint(x: 50, y: 50), c)
        #expect(!down.becameDrag(endingWith: nil))
        #expect(!down.becameDrag(endingWith: try mouse(.leftMouseUp, at: CGPoint(x: 52, y: 49), c)))
        #expect(down.becameDrag(endingWith: try mouse(.leftMouseUp, at: CGPoint(x: 60, y: 50), c)))
        finish()
    }

    @Test(arguments: [ViewMode.icons, .list]) func anythingElseCancelsAWaitingClick(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView
        c.content.renamer.clickDelay = 0.05
        func expectCancelled(_ what: Comment, _ action: () throws -> Void) async throws {
            select("one.txt", in: c)
            try click("one.txt", c)
            try action()
            try await Task.sleep(for: .milliseconds(200))
            #expect(editor(c) == nil, what)
        }
        try await expectCancelled("typing") { view.keyDown(with: try key("o", code: 31, c)) }
        try await expectCancelled("a shortcut") { _ = view.performKeyEquivalent(with: try key("d", .command, code: 2, c)) }
        try await expectCancelled("dragging") { view.mouseDragged(with: try mouse(.leftMouseDragged, c)) }
        try await expectCancelled("a right click") { _ = view.menu(for: try mouse(.rightMouseDown, c)) }
        try await expectCancelled("another selection") { select("two.txt", in: c) }
        try await expectCancelled("another window") { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: c.window) }
        try await expectCancelled("collapsing") { (c.window as? ClassicWindow)?.setShaded(true) }
        #expect(told.isEmpty)
        finish()
    }

    // MARK: Menus

    @Test func commandsNeedTheRightSelection() async throws {
        let c = try await show(.icons)
        let one = #selector(FolderWindowController.renameSelection(_:)), any = #selector(FolderWindowController.moveToTrash(_:))
        #expect(!isEnabled(one, c) && !isEnabled(any, c) && isEnabled(#selector(FolderWindowController.newFolder(_:)), c))
        select("one.txt", in: c)
        #expect(isEnabled(one, c) && isEnabled(any, c))
        select("one.txt", "two.txt", in: c)
        #expect(!isEnabled(one, c) && isEnabled(any, c))
        // Nobody should delete what they cannot see.
        (c.window as? ClassicWindow)?.setShaded(true)
        #expect(!isEnabled(any, c) && !isEnabled(#selector(FolderWindowController.newFolder(_:)), c))
        c.moveToTrash(nil)
        #expect(!commands.isRunning)
        finish()
    }

    @Test func disksCannotBeChanged() async throws {
        let state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320))
        let c = FolderWindowController(folder: FolderPath.computer, state: state, look: look, preferences: preferences, commands: commands)
        open.append(c)
        c.window?.orderFront(nil)
        try await wait("never loaded") { !c.tree.root.items.isEmpty }
        c.content.selectedURLs = [try #require(c.tree.root.items.first { $0.url.path == "/" }).url]
        #expect(!isEnabled(#selector(FolderWindowController.renameSelection(_:)), c) && !isEnabled(#selector(FolderWindowController.moveToTrash(_:)), c))
        #expect(!isEnabled(#selector(FolderWindowController.newFolder(_:)), c))
        #expect(c.contextMenu(onItems: true).items.map(\.title) == ["Open", "Get Info"])
        finish()
    }

    func rightClick(_ point: CGPoint, in view: NSView, _ c: FolderWindowController) throws -> NSMenu? {
        let at = view.convert(point, to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: c.window!.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let root = try #require(c.window?.contentView)
        return root.hitTest(root.superview?.convert(at, from: nil) ?? at)?.menu(for: event)
    }

    @Test(arguments: [ViewMode.icons, .list]) func rightClickMenus(mode: ViewMode) async throws {
        let c = try await show(mode), view = c.content.focusView
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let icon = try #require(c.iconFrame(for: folder.appendingPathComponent("one.txt"))), window = try #require(c.window)
        let point = view.convert(window.convertPoint(fromScreen: CGPoint(x: icon.midX, y: icon.midY)), from: nil)
        func titles(_ menu: NSMenu?) -> [String] { menu?.items.filter { !$0.isSeparatorItem && !$0.isAlternate }.map(\.title) ?? [] }

        #expect(titles(try rightClick(point, in: view, c)) == ["Open", "Open With", "Get Info", "Quick Look", "Copy", "Rename", "Duplicate", "Make Alias", "Label", "Move to Trash"])
        #expect(selected(c) == ["one.txt"])
        select("one.txt", "two.txt", in: c)
        #expect(titles(try rightClick(point, in: view, c)) == ["Open", "Open With", "Get Info", "Quick Look", "Copy", "Duplicate", "Make Alias", "Label", "Move to Trash"])
        #expect(selected(c) == ["one.txt", "two.txt"])
        let empty = CGPoint(x: 200, y: view.bounds.maxY - 10)
        #expect(titles(try rightClick(empty, in: view, c)) == ["New Folder", "Paste", "View", "Get Info"])
        #expect(selected(c).isEmpty)
        finish()
    }

    @Test func returnRenames() async throws {
        for mode in [ViewMode.icons, .list] {
            let c = try await show(mode)
            select("one.txt", in: c)
            c.content.focusView.keyDown(with: try key("\r", code: 36, c))
            #expect(editor(c) != nil)
        }
        finish()
    }

    @Test func shortcutsInTheMenuBar() throws {
        let items = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }
        func shortcut(_ title: String) throws -> String {
            let item = try #require(items.first { $0.title == title }, "\(title)"), m = item.keyEquivalentModifierMask
            return (m.contains(.control) ? "ctrl " : "") + (m.contains(.shift) ? "shift " : "") + (m.contains(.command) ? "cmd " : "") + item.keyEquivalent
        }
        #expect(try shortcut("New Folder") == "shift cmd n")
        #expect(try shortcut("Rename") == "\r")
        #expect(try shortcut("Duplicate") == "cmd d")
        #expect(try shortcut("Make Alias") == "ctrl cmd a")
        #expect(try shortcut("Move to Trash") == "cmd \u{8}")
        #expect(items.contains { $0.action == #selector(ClassicWindow.undo(_:)) && $0.keyEquivalent == "z" })
        #expect(items.contains { $0.action == #selector(ClassicWindow.redo(_:)) && $0.keyEquivalentModifierMask == [.command, .shift] })
        #expect(try shortcut("Go to Folder…") == "shift cmd g")
    }

    /// Uses the key itself, since Shift changes the character it types.
    @Test func shiftCommandPeriodIsShowHiddenFiles() throws {
        let menu = MainMenu.build(), target = MenuTarget()
        let item = try #require(menu.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == #selector(AppDelegate.toggleHiddenFiles(_:)) })
        item.target = target
        #expect(item.title == "Show Hidden Files" && item.menu?.title == "View")
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 47, keyDown: true))
        key.flags = [.maskCommand, .maskShift]
        #expect(menu.performKeyEquivalent(with: try #require(NSEvent(cgEvent: key))))
        #expect(target.count == 1)
    }

    // MARK: The whole app

    @Test(arguments: [ViewMode.icons, .list]) func hiddenFilesAreShownInEveryWindowAndRemembered(mode: ViewMode) async throws {
        try Data().write(to: folder.appendingPathComponent(".secret"))
        let app = app(), alpha = folder.appendingPathComponent("Alpha"), item = NSMenuItem(title: "", action: #selector(AppDelegate.toggleHiddenFiles(_:)), keyEquivalent: "")
        try Data().write(to: alpha.appendingPathComponent(".also"))
        [folder, alpha].forEach { app.openFolder($0) }
        try await wait("never opened") { app.windows.count == 2 && app.windows.values.allSatisfy { $0.tree.root.phase == .loaded } }
        let c = try #require(app.windows[folder.path]), other = try #require(app.windows[alpha.path])
        if mode == .list { c.viewAsList(nil) }
        #expect(app.validateMenuItem(item) && item.state == .off && !names(c).contains(".secret"))
        select("one.txt", in: c)
        app.toggleHiddenFiles(nil)
        try await wait("not shown") { self.names(c).contains(".secret") && self.names(other).contains(".also") }
        #expect(app.validateMenuItem(item) && item.state == .on && preferences.showsHiddenFiles)
        #expect(selected(c) == ["one.txt"])
        try await WindowTests.snapshot(c, "hidden-\(mode)")
        // Windows opened later follow it too.
        let beta = folder.appendingPathComponent("Beta")
        try Data().write(to: beta.appendingPathComponent(".third"))
        app.openFolder(beta)
        try await wait("not shown in a new window") { app.windows[beta.path].map(self.names) == [".third"] }
        app.toggleHiddenFiles(nil)
        try await wait("not hidden") { !self.names(c).contains(".secret") && self.names(other) == ["inner"] }
        #expect(selected(c) == ["one.txt"])
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func hiddenItemsHavePalerIcons() throws {
        func alpha(dimmed: Bool) throws -> CGFloat {
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let image = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.drawIcon(in: CGRect(x: 0, y: 0, width: 16, height: 16), selected: false, dimmed: dimmed)
            return try #require(rep.colorAt(x: 8, y: 8)).alphaComponent
        }
        #expect(try alpha(dimmed: false) == 1)
        #expect(abs(try alpha(dimmed: true) - 0.5) < 0.02)
    }

    func app() -> AppDelegate {
        AppDelegate(store: WindowStateStore(file: base.appendingPathComponent("state.json")), commands: commands, look: look, preferences: preferences)
    }

    @Test func windowsFollowRenamedFoldersAndCloseWhenTrashed() async throws {
        let app = app(), alpha = folder.appendingPathComponent("Alpha")
        app.openFolder(alpha)
        try await wait("never opened") { app.windows[alpha.path]?.tree.root.phase == .loaded }
        let frame = CGRect(x: 200, y: 150, width: 400, height: 300)
        app.windows[alpha.path]?.window?.setFrame(frame, display: false)
        app.windows[alpha.path]?.viewAsList(nil)
        _ = await commands.run(.rename(alpha, to: "Omega"))
        let omega = folder.appendingPathComponent("Omega")
        #expect(app.windows.keys.sorted() == [omega.path])
        let window = try #require(app.windows[omega.path]?.window)
        #expect(window.title == "Omega" && window.frame == frame && window.isVisible)
        try await wait("empty") { app.windows[omega.path]?.tree.root.items.map(\.name) == ["inner"] }
        #expect(find(ListOutlineView.self, in: window.contentView) != nil)
        _ = await commands.run(.trash([omega]))
        #expect(app.windows.isEmpty)
    }

    @Test func goingToAFileShowsItInItsFolder() async throws {
        let app = app()
        #expect(await app.go(to: folder.appendingPathComponent("one.txt").path) == nil)
        try await wait("not selected") { app.windows[self.folder.path].map(self.selected) == ["one.txt"] }
        // The window is already open this time.
        #expect(await app.go(to: folder.appendingPathComponent("two.txt").path) == nil)
        try await wait("not selected") { app.windows[self.folder.path].map(self.selected) == ["two.txt"] }
        #expect(await app.go(to: "/nonexistent/finderp") == "There is nothing at “/nonexistent/finderp”.")
        app.windows.values.forEach { $0.window?.close() }
    }

    @Test func goToFolderKeepsWhatWasTypedWhenNothingIsThere() async throws {
        var asked: [String] = [], reply: String? = "There is nothing there."
        let c = GoToFolderController { asked.append($0); return reply }
        c.showWindow(nil)
        c.field.stringValue = "~/nowhere"
        c.go(nil)
        try await wait("no message") { c.message.stringValue == "There is nothing there." }
        #expect(c.field.stringValue == "~/nowhere" && c.window?.isVisible == true)
        reply = nil
        c.go(nil)
        try await wait("still open") { c.window?.isVisible == false }
        #expect(asked == ["~/nowhere", "~/nowhere"])
    }
} }

private final class MenuTarget: NSObject {
    var count = 0
    @objc func toggleHiddenFiles(_ sender: Any?) { count += 1 }
}
