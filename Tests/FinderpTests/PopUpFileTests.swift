import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// Files and pop-up windows: drags over tabs, opening things, and tabs coming back.
extension WindowTests.FileCommandTests {
    private var alpha: URL { folder.appendingPathComponent("Alpha") }
    private func isOpen(_ url: URL, _ app: AppDelegate) -> Bool? { (app.windows[url.path]?.window as? ClassicWindow)?.popUp?.isOpen }

    /// `folder` in an ordinary window, and Beta as a closed tab, with the pointer over it.
    private func withTab(isHeld: @escaping () -> Bool = { true }) async throws -> (app: AppDelegate, folder: FolderWindowController, beta: FolderWindowController, tab: ClassicWindow) {
        let (app, c) = try await springApp(isHeld: isHeld)
        let (b, w) = try await tab(beta, app)
        return (app, c, b, w)
    }
    private func tab(_ url: URL, _ app: AppDelegate) async throws -> (FolderWindowController, ClassicWindow) {
        app.openFolder(url)
        try await wait("never opened") { app.windows[url.path]?.tree.root.phase == .loaded && app.windows[url.path]?.window?.isVisible == true }
        let c = try #require(app.windows[url.path]), w = try #require(c.window as? ClassicWindow)
        c.viewAsPopUpWindow(nil)
        w.setShaded(true)
        w.mouseLocation = { [weak w] in w.map { CGPoint(x: $0.tabFrame.midX, y: $0.tabFrame.minY + 5) } ?? .zero }
        return (c, w)
    }
    private func overTab(_ urls: [URL], _ w: ClassicWindow, allowing mask: NSDragOperation = everything) -> FakeDrag {
        let board = Self.newPasteboard()
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        return FakeDrag(board, at: w.convertPoint(fromScreen: CGPoint(x: w.tabFrame.midX, y: w.tabFrame.midY)), mask, w)
    }
    private func close(_ app: AppDelegate) { app.windows.values.forEach { $0.window?.close() } }

    // MARK: Dragging over tabs

    @Test func droppingOnAClosedTabPutsThingsInItsFolder() async throws {
        let (app, _, b, w) = try await withTab(), view = try #require(w.contentView), info = overTab([item("one.txt")], w)
        #expect(Set(DropHandler.types).isSubset(of: view.registeredDraggedTypes))
        #expect(view.draggingEntered(info) == .move && view.draggingUpdated(info) == .move && w.isDropTarget)
        try await WindowTests.snapshot(b, "popup-drop")
        #expect(view.prepareForDragOperation(info) && view.performDragOperation(info) && !w.isDropTarget)
        try await wait("not moved") { (try? self.disk("Sample/Beta")) == ["one.txt"] }
        #expect(w.popUp?.isOpen == false)
        close(app)
    }

    @Test func aTabThatCannotTakeTheDragSaysSo() async throws {
        let (app, _, _, w) = try await withTab(), view = try #require(w.contentView)
        // Already there, or the folder itself.
        try Data().write(to: beta.appendingPathComponent("here"))
        #expect(view.draggingEntered(overTab([beta.appendingPathComponent("here")], w)) == [] && !w.isDropTarget)
        view.draggingExited(nil)
        let itself = overTab([beta], w)
        #expect(view.draggingEntered(itself) == [] && !view.performDragOperation(itself))
        try await Task.sleep(for: .milliseconds(300))
        #expect(w.popUp?.isOpen == false)
        close(app)
    }

    @Test func onlyTheTabTakesDragsAndOnlyOfAPopUp() async throws {
        let (app, c, _, w) = try await withTab(), view = try #require(w.contentView), info = overTab([item("one.txt")], w)
        w.setShaded(false)
        info.draggingLocation = CGPoint(x: w.contentArea.midX, y: w.frame.height - 30)
        #expect(view.draggingEntered(info) == [] && !w.isDropTarget)
        info.draggingLocation = w.convertPoint(fromScreen: CGPoint(x: w.tabFrame.midX, y: w.tabFrame.midY))
        #expect(view.draggingUpdated(info) == .move && w.isDropTarget)
        info.draggingLocation = CGPoint(x: w.contentArea.midX, y: w.frame.height - 30)
        #expect(view.draggingUpdated(info) == [] && !w.isDropTarget)
        #expect(c.window?.contentView?.registeredDraggedTypes.isEmpty == true)
        w.becomeOrdinary()
        #expect(view.registeredDraggedTypes.isEmpty)
        close(app)
    }

    @Test func holdingADragOverATabOpensItSoonerThanAFolder() async throws {
        let (app, _, b, w) = try await withTab(), view = try #require(w.contentView)
        preferences.springDelay = 2
        let info = overTab([item("one.txt")], w)
        _ = view.draggingEntered(info)
        #expect(w.popUp?.isOpen == false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(w.popUp?.isOpen == false)
        try await wait("did not open") { w.popUp?.isOpen == true }
        // It stays open while the drag is over it.
        try await Task.sleep(for: .milliseconds(800))
        #expect(w.popUp?.isOpen == true)
        // It closes as soon as it takes the drop, wherever inside that is.
        let inside = try drag([item("one.txt")], over: nil, b)
        #expect(b.content.focusView.draggingEntered(inside) == .move && w.isDropTarget && b.content.focusView.performDragOperation(inside))
        #expect(w.popUp?.isOpen == false)
        try await wait("not moved") { (try? self.disk("Sample/Beta")) == ["one.txt"] }
        close(app)
    }

    @Test func aTabStaysClosedIfFoldersDoNotSpring() async throws {
        let (app, _, _, w) = try await withTab(), view = try #require(w.contentView)
        preferences.springsFolders = false
        #expect(view.draggingEntered(overTab([item("one.txt")], w)) == .move)
        try await Task.sleep(for: .milliseconds(500))
        #expect(w.popUp?.isOpen == false)
        close(app)
    }

    @Test func aTabThatOpenedClosesWhenTheDragLeaves() async throws {
        let (app, _, _, w) = try await withTab(), view = try #require(w.contentView)
        _ = view.draggingEntered(overTab([item("one.txt")], w))
        try await wait("did not open") { w.popUp?.isOpen == true }
        view.draggingExited(nil)
        w.mouseLocation = { [weak w] in w.map { CGPoint(x: $0.frame.maxX + 100, y: 5) } ?? .zero }
        try await wait("left open") { w.popUp?.isOpen == false }
        #expect(w.isVisible && app.windows.count == 2)
        close(app)
    }

    @Test func aTabThatOpenedClosesWhenTheDragEnds() async throws {
        var isHeld = true
        let (app, _, _, w) = try await withTab { isHeld }, view = try #require(w.contentView)
        _ = view.draggingEntered(overTab([item("one.txt")], w))
        try await wait("did not open") { w.popUp?.isOpen == true }
        isHeld = false
        try await wait("left open") { w.popUp?.isOpen == false }
        #expect(w.isVisible && app.windows.count == 2)
        close(app)
    }

    @Test func oneOpenedByHandStaysOpenAfterADrop() async throws {
        let (app, _, b, w) = try await withTab()
        w.setShaded(false)
        let info = try drag([item("one.txt")], over: nil, b)
        #expect(b.content.focusView.draggingEntered(info) == .move && b.content.focusView.performDragOperation(info))
        try await wait("not moved") { self.names(b) == ["one.txt"] }
        #expect(w.popUp?.isOpen == true)
        close(app)
    }

    @Test func aFolderInsideOpensAWindowAndThePopUpCloses() async throws {
        var isHeld = true
        try FileManager.default.createDirectory(at: item("Beta/Inside"), withIntermediateDirectories: true)
        let (app, _, b, w) = try await withTab { isHeld }, view = try #require(w.contentView), inside = item("Beta/Inside")
        _ = view.draggingEntered(overTab([item("one.txt")], w))
        try await wait("did not open") { w.popUp?.isOpen == true && self.names(b) == ["Inside"] }
        view.draggingExited(nil)
        _ = b.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Inside", b))
        try await wait("did not spring") { app.windows[inside.path]?.tree.root.phase == .loaded && app.windows[inside.path]?.window?.isVisible == true }
        let last = try #require(app.windows[inside.path])
        #expect(w.popUp?.isOpen == false && !last.isPopUp)
        let info = try drag([item("one.txt")], over: nil, last)
        #expect(last.content.focusView.draggingEntered(info) == .move && last.content.focusView.performDragOperation(info))
        isHeld = false
        try await wait("not moved") { self.names(last) == ["one.txt"] }
        try await Task.sleep(for: .milliseconds(600))
        #expect(app.windows[inside.path] === last && w.popUp?.isOpen == false)
        close(app)
    }

    @Test func goingToAnotherTabClosesWhatSprangOpen() async throws {
        let (app, _, _, w) = try await withTab(), (_, other) = try await tab(alpha, app)
        _ = w.contentView?.draggingEntered(overTab([item("one.txt")], w))
        try await wait("did not open") { w.popUp?.isOpen == true }
        w.contentView?.draggingExited(nil)
        _ = other.contentView?.draggingEntered(overTab([item("one.txt")], other))
        try await wait("did not open the other") { other.popUp?.isOpen == true }
        #expect(w.popUp?.isOpen == false)
        try await Task.sleep(for: .milliseconds(600))
        #expect(other.popUp?.isOpen == true)
        close(app)
    }

    @Test func holdingADragOverAFolderOpensItsTab() async throws {
        var isHeld = true
        let (app, c, _, w) = try await withTab { isHeld }
        _ = c.content.focusView.draggingEntered(try drag([item("one.txt")], over: "Beta", c))
        try await wait("did not open") { w.popUp?.isOpen == true }
        isHeld = false
        try await wait("left open") { w.popUp?.isOpen == false }
        #expect(w.isVisible)
        close(app)
    }

    // MARK: Opening things

    @Test func openingAnItemClosesThePopUp() async throws {
        let app = app()
        let (c, w) = try await tab(folder, app)
        w.setShaded(false)
        select("Alpha", in: c)
        c.openSelection(nil)
        #expect(w.popUp?.isOpen == false)
        try await wait("never opened") { app.windows[self.alpha.path]?.window?.isVisible == true }
        #expect(w.isVisible && w.popUp?.isOpen == false && app.windows[alpha.path]?.isPopUp == false)
        close(app)
    }

    // MARK: Coming back

    private func ordinary(_ url: URL, _ app: AppDelegate) async throws -> ClassicWindow {
        app.openFolder(url)
        try await wait("never opened") { app.windows[url.path]?.window?.isVisible == true }
        return try #require(app.windows[url.path]?.window as? ClassicWindow)
    }
    private func isShown(_ url: URL, _ app: AppDelegate) -> Bool { app.windows[url.path]?.window?.isVisible == true }

    @Test func openWindowsAreListedForNextTime() async throws {
        let app = app()
        #expect(preferences.openFolders.isEmpty)
        let a = try await ordinary(alpha, app), (_, w) = try await tab(beta, app)
        #expect(preferences.openFolders.sorted() == [alpha.path, beta.path])
        a.close()
        #expect(preferences.openFolders == [beta.path])
        w.close()
        #expect(preferences.openFolders.isEmpty)
    }

    /// macOS closes every window of an app that quits, after telling it.
    @Test func quittingKeepsTheListInTheOrderOfTheWindows() async throws {
        let app = app()
        _ = try await tab(beta, app)
        let a = try await ordinary(alpha, app), b = try await ordinary(folder, app)
        a.orderFront(nil)
        b.order(.below, relativeTo: a.windowNumber)
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        close(app)
        #expect(app.windows.isEmpty && preferences.openFolders.count == 3)
        #expect(preferences.openFolders.filter { $0 != beta.path } == [folder.path, alpha.path])
    }

    @Test func windowsAndTabsComeBack() async throws {
        let first = app(), (_, one) = try await tab(beta, first), (_, two) = try await tab(folder, first), places = [one.popUp, two.popUp]
        let a = try await ordinary(alpha, first)
        a.setFrame(CGRect(x: 240, y: 260, width: 420, height: 310), display: false)
        two.setShaded(false)
        // Saving happens a moment later.
        try await Task.sleep(for: .milliseconds(200))
        preferences.newWindowFolder = item("Other")
        try FileManager.default.createDirectory(at: item("Other"), withIntermediateDirectories: true)
        first.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        close(first)
        // Gone is no longer there.
        preferences.openFolders.append(item("Gone").path)
        first.restoreWindows()
        try await wait("never came back") { [self.alpha, self.beta, self.folder].allSatisfy { self.isShown($0, first) } }
        let back = try [beta, folder].map { try #require(first.windows[$0.path]?.window as? ClassicWindow) }
        #expect(back.map { $0.popUp?.tabX } == places.map { $0?.tabX } && back.allSatisfy { $0.popUp?.isOpen == false })
        #expect(first.windows[alpha.path]?.window?.frame == CGRect(x: 240, y: 260, width: 420, height: 310))
        try await Task.sleep(for: .milliseconds(300))
        // Something came back, so there is no need for a new window.
        #expect(first.windows.count == 3)
        close(first)
    }

    @Test func aNewWindowOpensIfOnlyTabsComeBack() async throws {
        let app = app(), (_, w) = try await tab(beta, app)
        try await Task.sleep(for: .milliseconds(200))
        w.close()
        preferences.newWindowFolder = alpha
        preferences.openFolders = [beta.path]
        app.restoreWindows()
        try await wait("never came back") { self.isShown(self.beta, app) }
        try await wait("no new window") { self.isShown(self.alpha, app) }
        #expect(isOpen(beta, app) == false && app.windows.count == 2)
        close(app)
    }

    @Test func aFolderBeingOpenedDoesNotComeBackTwice() async throws {
        let app = app(), (_, w) = try await tab(beta, app)
        try await Task.sleep(for: .milliseconds(200))
        w.close()
        preferences.openFolders = [beta.path]
        app.openFolder(beta)
        app.restoreWindows()
        try await wait("never opened") { self.isOpen(self.beta, app) == true }
        try await Task.sleep(for: .milliseconds(200))
        #expect(isOpen(beta, app) == true && app.windows.count == 1)
        #expect(NSApp.windows.filter { ($0 as? ClassicWindow)?.popUp != nil && $0.isVisible }.count == 1)
        close(app)
    }
}
