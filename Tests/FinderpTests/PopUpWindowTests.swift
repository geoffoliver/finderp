import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore
@testable import FinderpSkin

/// Windows with a tab at the bottom of the screen.
extension WindowTests.FileCommandTests {
    private typealias Folder = FolderWindowController
    private var alpha: URL { folder.appendingPathComponent("Alpha") }
    private var bottom: CGFloat { NSScreen.screens[0].frame.minY }
    private func start(_ url: URL? = nil, in app: AppDelegate) async throws -> (FolderWindowController, ClassicWindow) {
        app.openFolder(url ?? folder)
        return try await arrive(url ?? folder, app)
    }
    private func arrive(_ url: URL, _ app: AppDelegate) async throws -> (FolderWindowController, ClassicWindow) {
        try await wait("never opened \(url.lastPathComponent)") { app.windows[url.path]?.tree.root.phase == .loaded && app.windows[url.path]?.window?.isVisible == true }
        let c = try #require(app.windows[url.path])
        return (c, try #require(c.window as? ClassicWindow))
    }
    private func close(_ app: AppDelegate) { app.windows.values.forEach { $0.window?.close() } }
    private func state(_ action: Selector, _ c: FolderWindowController) -> NSControl.StateValue {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        _ = c.validateMenuItem(item)
        return item.state
    }

    @Test func theMenuTurnsAWindowIntoAPopUpAndBack() async throws {
        let app = app(), (c, w) = try await start(in: app), before = w.frame, content = w.contentArea.size
        #expect(state(#selector(Folder.viewAsWindow(_:)), c) == .on && state(#selector(Folder.viewAsPopUpWindow(_:)), c) == .off)
        c.viewAsPopUpWindow(nil)
        #expect(state(#selector(Folder.viewAsWindow(_:)), c) == .off && state(#selector(Folder.viewAsPopUpWindow(_:)), c) == .on)
        #expect(w.popUp?.isOpen == true && w.frame.minY == bottom && w.contentArea.size == content)
        w.contentView?.layoutSubtreeIfNeeded()
        let container = try #require(find(FolderContainerView.self, in: w.contentView))
        #expect(container.frame == w.contentArea && !container.isHidden && w.contentArea.minY == 25)
        #expect(w.contentView?.subviews.compactMap { $0 as? TitleBarBoxView }.allSatisfy(\.isHidden) == true)
        c.viewAsWindow(nil)
        #expect(w.popUp == nil && w.frame == before)
        close(app)
    }

    @Test func theTabOpensAndCloses() throws {
        let w = ScriptedWindow(frame: CGRect(x: 100, y: 200, width: 400, height: 300), content: NSView(), appearance: look)
        w.title = "Documents"
        w.orderFront(nil)
        var changes = 0
        w.onShadeChange = { changes += 1 }
        w.becomePopUp(PopUpPlace(tabX: 60, bottom: bottom, content: CGSize(width: 388, height: 270), isOpen: true))
        let open = w.frame, tab = w.tabFrame
        #expect(tab.minX == 60 && tab.height == 19 && tab.maxY == open.maxY)
        changes = 0
        try w.press(CGPoint(x: tab.midX - open.minX, y: open.height - 9))
        #expect(w.popUp?.isOpen == false && w.isShaded && w.frame.minY == bottom && w.frame.height == 19 && w.frame.minX == 60 && changes == 1)
        #expect(w.expandedFrame == open)
        try w.press(CGPoint(x: 20, y: 9))
        #expect(w.popUp?.isOpen == true && w.frame == open && changes == 2)
        // Letting go elsewhere does nothing.
        try w.press(CGPoint(x: tab.midX - open.minX, y: open.height - 9), dragTo: CGPoint(x: 200, y: 50))
        #expect(w.popUp?.isOpen == true)
        // Beside the tab there is nothing to click.
        #expect(w.contentView?.hitTest(CGPoint(x: open.width - 20, y: open.height - 5)) == nil)
        w.close()
    }

    @Test func closingOnlyClosesTheTab() async throws {
        let app = app(), (c, w) = try await start(in: app)
        c.viewAsPopUpWindow(nil)
        w.performClose(nil)
        #expect(w.isVisible && w.popUp?.isOpen == false && app.windows.count == 1)
        w.performClose(nil)
        #expect(w.isVisible && !w.validateMenuItem(NSMenuItem(title: "", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")))
        #expect(!isEnabled(#selector(Folder.paste(_:)), c))
        // Opening the folder again opens it.
        app.openFolder(folder)
        #expect(w.popUp?.isOpen == true)
        w.close()
        #expect(app.windows.isEmpty)
    }

    @Test func popUpsAreRememberedAndOpen() async throws {
        let app = app(), (c, w) = try await start(in: app), before = w.frame
        c.viewAsPopUpWindow(nil)
        w.performClose(nil)
        #expect(c.state?.frame == before && c.state?.popUp?.isOpen == false && c.state?.isShaded == false)
        let place = c.state?.popUp
        // Saving happens a moment later.
        try await Task.sleep(for: .milliseconds(100))
        w.close()
        let (again, reopened) = try await start(in: app)
        #expect(reopened.popUp?.tabX == place?.tabX && reopened.popUp?.content == place?.content && reopened.popUp?.isOpen == true)
        again.viewAsWindow(nil)
        #expect(reopened.frame == before)
        close(app)
    }

    @Test func tabsStandSideBySide() async throws {
        let app = app(), (a, first) = try await start(in: app), (b, second) = try await start(alpha, in: app)
        a.viewAsPopUpWindow(nil)
        b.viewAsPopUpWindow(nil)
        #expect(first.tabFrame.maxX < second.tabFrame.minX || second.tabFrame.maxX < first.tabFrame.minX)
        close(app)
    }

    @Test func aPopUpKeepsItsFolder() async throws {
        preferences.reusesWindow = true
        let app = app(), (c, w) = try await start(in: app)
        c.viewAsPopUpWindow(nil)
        #expect(find(FolderContainerView.self, in: w.contentView)?.travel == nil)
        c.content.selectedURLs = Set(c.tree.root.items.filter { $0.name == "Alpha" }.map(\.url))
        c.openSelection(nil)
        let (_, other) = try await arrive(alpha, app)
        #expect(other !== w && app.windows.count == 2 && w.popUp != nil && other.popUp == nil)
        close(app)
    }

    @Test func newSkinsAndNamesKeepTheTabInPlace() {
        let w = ClassicWindow(frame: CGRect(x: 100, y: 200, width: 400, height: 300), content: NSView(), appearance: look)
        w.title = "A"
        w.becomePopUp(PopUpPlace(tabX: 60, bottom: bottom, content: CGSize(width: 388, height: 270), isOpen: false))
        let short = w.frame.width
        w.title = "A longer name"
        #expect(w.frame.width > short && w.frame.minX == 60)
        look.choose("system7")
        #expect(w.frame.height == look.skin.metrics.popUp.tabHeight && w.frame.minY == bottom && w.tabFrame.minX == 60)
        w.setShaded(false)
        #expect(w.contentArea.size == CGSize(width: 388, height: 270))
        look.choose("platinum")
        #expect(w.contentArea.size == CGSize(width: 388, height: 270))
    }

    @Test(arguments: ["platinum", "system7"]) func activePopUpPictures(_ id: String) async throws {
        look.choose(id)
        let state = FolderViewState(frame: CGRect(x: 120, y: 300, width: 440, height: 240), popUp: PopUpPlace(tabX: 2, bottom: bottom, content: CGSize(width: 420, height: 200), isOpen: true))
        let w = ActiveWindow(frame: state.frame, content: NSView(), appearance: look)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands, takingOver: w)
        w.orderFront(nil)
        w.becomePopUp(try #require(state.popUp))
        try await wait("never loaded") { c.tree.root.phase == .loaded }
        try await WindowTests.snapshot(c, "popup-\(id)-active")
        w.close()
    }

    @Test(arguments: ["platinum", "system7"]) func popUpPictures(_ id: String) async throws {
        look.choose(id)
        let app = app(), (c, w) = try await start(in: app)
        c.viewAsPopUpWindow(nil)
        try await WindowTests.snapshot(c, "popup-\(id)")
        w.performClose(nil)
        try await WindowTests.snapshot(c, "popup-\(id)-closed")
        close(app)
    }
}
