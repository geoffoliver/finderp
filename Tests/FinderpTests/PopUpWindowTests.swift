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
    /// Its contents are 388 by 270, which makes it 397 by 296 in Platinum.
    private func popUp(tabX: CGFloat = 60, isOpen: Bool = true) -> ScriptedWindow {
        let w = ScriptedWindow(frame: CGRect(x: 100, y: 200, width: 400, height: 300), content: NSView(), appearance: look)
        w.title = "Documents"
        w.orderFront(nil)
        w.becomePopUp(PopUpPlace(tabX: tabX, bottom: bottom, content: CGSize(width: 388, height: 270), isOpen: isOpen))
        return w
    }
    private func outlines(except old: [NSWindow] = []) -> [NSWindow] {
        NSApp.windows.filter { window in window is OutlineWindow && window.isVisible && !old.contains { $0 === window } }
    }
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
        // A drag is not a click, even a sideways one that leads nowhere.
        try w.press(CGPoint(x: tab.midX - open.minX, y: open.height - 9), dragTo: CGPoint(x: 200, y: open.height - 9))
        #expect(w.popUp?.isOpen == true && w.frame == open)
        // Beside the tab there is nothing to click.
        #expect(w.contentView?.hitTest(CGPoint(x: open.width - 20, y: open.height - 5)) == nil)
        w.close()
    }

    @Test func anotherWindowBecomingActiveClosesIt() {
        let w = popUp(), other = ClassicWindow(frame: CGRect(x: 300, y: 300, width: 300, height: 200), content: NSView(), appearance: look)
        // Tests cannot count on being the active app.
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: w)
        #expect(w.popUp?.isOpen == true)
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: other)
        #expect(w.popUp?.isOpen == false)
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: other)
        #expect(w.popUp?.isOpen == false && other.popUp == nil && !other.isShaded)
        w.close()
    }

    @Test func clickingTheTabOfAnInactiveOneOnlyMakesItActive() throws {
        let w = popUp(), open = w.frame, tab = CGPoint(x: 20, y: w.frame.height - 9)
        w.isActiveForClicks = false
        try w.press(tab)
        #expect(w.popUp?.isOpen == true && w.frame == open)
        w.isActiveForClicks = true
        try w.press(tab)
        #expect(w.popUp?.isOpen == false)
        // A closed tab opens at the first click.
        w.isActiveForClicks = false
        try w.press(CGPoint(x: 20, y: 9))
        #expect(w.popUp?.isOpen == true)
        w.close()
    }

    /// macOS can make a window active before it hands over the click that did it.
    @Test func theClickThatMakesAWindowActiveIsKnown() throws {
        let w = ClassicWindow(frame: CGRect(x: 100, y: 200, width: 400, height: 300), content: NSView(), appearance: look)
        func click(_ later: TimeInterval) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + later,
                                            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        #expect(try !w.wasActive(before: click(1)))
        let first = try click(-0.01)
        w.becomeKey()
        #expect(try !w.wasActive(before: first) && w.wasActive(before: click(1)))
        w.resignKey()
        #expect(try !w.wasActive(before: click(1)))
    }

    @Test func aClosedTabCanBeDraggedAlong() throws {
        // One may still be flying from the test before.
        let w = popUp(isOpen: false), old = outlines()
        try w.press(CGPoint(x: 20, y: 9), dragTo: CGPoint(x: 320, y: 9))
        #expect(w.popUp?.isOpen == false && w.tabFrame.minX == 360 && w.frame.minY == bottom)
        #expect(outlines(except: old).isEmpty)
        w.close()
    }

    @Test func aTabDroppedOnAnotherSlidesClear() throws {
        let w = popUp(tabX: 500, isOpen: false), other = popUp(isOpen: false)
        try w.press(CGPoint(x: 20, y: 9), dragTo: CGPoint(x: 20 - 420, y: 9))
        #expect(w.tabFrame.minX > other.tabFrame.maxX && w.tabFrame.minX < other.tabFrame.maxX + 8)
        w.close(); other.close()
    }

    @Test func aTabPulledPartOfTheWayUpOpensThere() throws {
        let w = popUp(), full = w.frame
        w.setShaded(true)
        try w.press(CGPoint(x: 20, y: 9), dragTo: CGPoint(x: 20, y: 109))
        #expect(w.popUp?.isOpen == true && w.frame.maxY == bottom + 119 && w.frame.size == full.size && w.tabFrame.minX == 60)
        // A few points more.
        try w.press(CGPoint(x: 20, y: w.frame.height - 9), dragTo: CGPoint(x: 60, y: w.frame.height + 1))
        #expect(w.frame.maxY == bottom + 129 && w.tabFrame.minX == 60)
        #expect(w.expandedFrame == full)
        w.setShaded(true)
        w.setShaded(false)
        #expect(w.frame == full)
        w.close()
    }

    @Test(arguments: [true, false]) func aTabPulledClearIsAWindowThere(isOpen: Bool) throws {
        let w = popUp(isOpen: isOpen), top = w.frame.maxY, left = w.expandedFrame.minX, up: CGFloat = isOpen ? 60 : 400
        try w.press(CGPoint(x: 20, y: w.frame.height - 9), dragTo: CGPoint(x: 50, y: w.frame.height - 9 + up))
        #expect(w.popUp == nil && !w.isShaded)
        #expect(w.frame.maxY == top + up && w.frame.minX == left + 30 && w.contentArea.size == CGSize(width: 388, height: 270))
        w.close()
    }

    @Test func anOpenOneDraggedToTheBottomClosesAndTheNextWindowIsActive() throws {
        let next = KeyWindow(frame: CGRect(x: 300, y: 300, width: 300, height: 200), content: NSView(), appearance: look)
        next.orderFront(nil)
        let w = popUp()
        try w.press(CGPoint(x: 20, y: w.frame.height - 9), dragTo: CGPoint(x: 120, y: 6))
        #expect(w.popUp?.isOpen == false && w.tabFrame.minX == 160 && w.frame.minY == bottom && next.wasMadeKey)
        w.close(); next.close()
    }

    @Test func aWindowDraggedToTheBottomBecomesATab() async throws {
        let next = KeyWindow(frame: CGRect(x: 300, y: 300, width: 300, height: 200), content: NSView(), appearance: look)
        next.orderFront(nil)
        let before = CGRect(x: 100, y: 300, width: 400, height: 300)
        let w = ScriptedWindow(frame: before, content: NSView(), appearance: look), content = w.contentArea.size
        w.title = "Documents"
        w.orderFront(nil)
        let old = outlines()
        var isDown = true, pointer = CGPoint(x: 150, y: 591)
        w.isMouseDown = { isDown }
        w.mouseLocation = { pointer }
        w.followTitleDrag(from: pointer)
        pointer = CGPoint(x: 250, y: 300)
        try await Task.sleep(for: .milliseconds(60))
        #expect(w.alphaValue == 1 && outlines(except: old).isEmpty)
        // macOS moves the window itself.
        w.setFrameOrigin(CGPoint(x: 220, y: bottom - 285))
        pointer = CGPoint(x: 270, y: bottom + 6)
        try await wait("never took the shape of a tab") { w.alphaValue == 0 && !outlines(except: old).isEmpty }
        #expect(w.popUp == nil)
        isDown = false
        try await wait("never became a tab") { w.popUp != nil }
        #expect(w.popUp?.isOpen == false && w.popUp?.content == content && w.tabFrame.minX == 222 && w.frame.minY == bottom && w.alphaValue == 1 && next.wasMadeKey)
        #expect(outlines(except: old).isEmpty)
        w.becomeOrdinary()
        #expect(w.frame == before)
        w.close(); next.close()
    }

    @Test func clickingTheTitleOfALowWindowDoesNothing() async throws {
        let w = ScriptedWindow(frame: CGRect(x: 100, y: bottom - 280, width: 400, height: 300), content: NSView(), appearance: look)
        w.orderFront(nil)
        var isDown = true
        let pointer = CGPoint(x: 150, y: bottom + 10)
        w.isMouseDown = { isDown }
        w.mouseLocation = { pointer }
        w.followTitleDrag(from: pointer)
        try await Task.sleep(for: .milliseconds(60))
        #expect(w.alphaValue == 1)
        isDown = false
        try await Task.sleep(for: .milliseconds(150))
        #expect(w.popUp == nil)
        w.close()
    }

    @Test func outlinesFollowTheDragAndTheWindowWaits() throws {
        let w = popUp(tabX: 300), open = w.frame, area = w.contentArea, y = open.height - area.minY - 5, old = outlines()
        var seen: [CGRect] = []
        func picture(_ name: String) {
            w.beforeRelease = {
                #expect(w.frame == open)
                guard let shown = self.outlines(except: old).first, let view = shown.contentView else { Issue.record("no outline"); return }
                seen.append(shown.frame)
                guard let out = ProcessInfo.processInfo.environment["FINDERP_SNAPSHOTS"], let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
            }
        }
        picture("outline-grip")
        try w.press(CGPoint(x: area.maxX - 5, y: y), dragTo: CGPoint(x: area.maxX - 65, y: y - 40))
        w.becomePopUp(PopUpPlace(tabX: 300, bottom: bottom, content: CGSize(width: 388, height: 270), isOpen: true))
        picture("outline-raised")
        try w.press(CGPoint(x: 20, y: open.height - 9), dragTo: CGPoint(x: 20, y: open.height - 109))
        // The shadow is left out, and nothing shows below the screen.
        #expect(seen == [CGRect(x: open.minX, y: bottom, width: open.width - 61, height: open.height - 40), CGRect(x: open.minX, y: bottom, width: open.width - 1, height: open.height - 100)])
        #expect(outlines(except: old).isEmpty)
        w.close()
    }

    @Test func aWindowDraggedElsewhereStaysOne() async throws {
        let w = ScriptedWindow(frame: CGRect(x: 100, y: 300, width: 400, height: 300), content: NSView(), appearance: look)
        w.orderFront(nil)
        var isDown = true, pointer = CGPoint(x: 150, y: 591)
        w.isMouseDown = { isDown }
        w.mouseLocation = { pointer }
        w.followTitleDrag(from: pointer)
        pointer.y = bottom + 5
        try await wait("never took the shape of a tab") { w.alphaValue == 0 }
        pointer.y = bottom + 200
        try await wait("never came back") { w.alphaValue == 1 }
        isDown = false
        try await Task.sleep(for: .milliseconds(120))
        #expect(w.popUp == nil && w.alphaValue == 1)
        w.close()
    }

    @Test(arguments: ["platinum", "system7"]) func theGripsResize(_ id: String) throws {
        look.choose(id)
        let w = popUp(tabX: 300), open = w.frame, area = w.contentArea, tab = w.tabFrame
        var changes = 0
        w.onShadeChange = { changes += 1 }
        let y = open.height - area.minY - 5
        try w.press(CGPoint(x: area.maxX - 5, y: y), dragTo: CGPoint(x: area.maxX + 55, y: y + 40))
        #expect(w.frame == CGRect(x: open.minX, y: open.minY, width: open.width + 60, height: open.height + 40) && w.tabFrame.minX == tab.minX)
        #expect(w.popUp?.content == CGSize(width: 448, height: 310) && w.contentArea.size == CGSize(width: 448, height: 310) && changes == 1)
        // The left one moves the left edge out from the tab.
        try w.press(CGPoint(x: area.minX + 5, y: y + 40), dragTo: CGPoint(x: area.minX - 45, y: y + 40))
        #expect(w.frame == CGRect(x: open.minX - 50, y: open.minY, width: open.width + 110, height: open.height + 40) && w.tabFrame.minX == tab.minX)
        // The tab keeps its place along the window, closed and open.
        w.setShaded(true)
        #expect(w.frame.minX == tab.minX)
        try w.press(CGPoint(x: 20, y: 9), dragTo: CGPoint(x: 40, y: 9))
        w.setShaded(false)
        #expect(w.frame.minX == open.minX - 30)
        w.close()
    }

    @Test func aGripHidesNothingMore() throws {
        let w = popUp(isOpen: false)
        try w.press(CGPoint(x: 20, y: 9), dragTo: CGPoint(x: 20, y: 159))
        let below = w.frame.minY, height = w.frame.height, area = w.contentArea
        let y = height - area.minY - 5
        try w.press(CGPoint(x: area.maxX - 5, y: y), dragTo: CGPoint(x: area.maxX - 5, y: y + 30))
        #expect(w.frame.minY == below && w.frame.height == height + 30)
        // The strip and grips always stay in reach.
        try w.press(CGPoint(x: area.maxX - 5, y: y + 30), dragTo: CGPoint(x: area.maxX - 5, y: y - 200))
        #expect(w.frame.height == 120 && w.frame.maxY >= bottom + 60)
        w.close()
    }

    @Test func aClosedTabHasNoGrips() throws {
        let w = popUp(), area = w.contentArea, view = try #require(w.contentView as? ClassicFrameView)
        #expect(view.grip(at: CGPoint(x: area.minX + 3, y: area.minY + 3)) == .left && view.grip(at: CGPoint(x: area.maxX - 3, y: area.minY + 3)) == .right)
        #expect(view.grip(at: CGPoint(x: area.midX, y: area.minY + 3)) == nil)
        w.setShaded(true)
        #expect(view.grip(at: CGPoint(x: area.minX + 3, y: 10)) == nil)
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

/// macOS offers to fill part of the screen with a window, and resizes only those with its own flag.
extension WindowTests.FileCommandTests {
    private var tileLeft: Selector { NSSelectorFromString("_zoomLeft:") }
    private func tileable() async throws -> ScriptedWindow {
        let w = ScriptedWindow(frame: CGRect(x: 100, y: 300, width: 400, height: 300), content: NSView(), appearance: look)
        w.orderFront(nil)
        // macOS does nothing with one that has only just appeared.
        try await Task.sleep(for: .milliseconds(300))
        return w
    }

    @Test func draggingTheTitleLetsMacOSTileTheWindow() async throws {
        let w = try await tileable(), screen = try #require(w.screen).visibleFrame
        var isDown = true
        w.isMouseDown = { isDown }
        w.mouseLocation = { CGPoint(x: 150, y: 591) }
        // Otherwise macOS would cover the corners of the boxes.
        #expect(!w.styleMask.contains(.resizable))
        w.followTitleDrag(from: CGPoint(x: 150, y: 591))
        isDown = false
        try #require(w.responds(to: tileLeft))
        w.perform(tileLeft, with: nil)
        try await wait("not resized") { w.frame.height > 0.9 * screen.height && abs(w.frame.width - screen.width / 2) < 20 }
        try await wait("still has the flag") { !w.styleMask.contains(.resizable) }
        // System Settings can leave a margin around tiled windows.
        #expect(abs(w.frame.minX - screen.minX) < 20 && abs(w.frame.minY - screen.minY) < 20 && abs(w.frame.height - screen.height) < 40)
        #expect(w.contentArea.height > 0.8 * screen.height)
        w.close()
    }

    @Test func commandsInTheWindowMenuCanTileTheWindow() async throws {
        let w = try await tileable(), menu = try #require(NSApp.windowsMenu), sizes = NSMenu(), item = NSMenuItem(title: "Left", action: tileLeft, keyEquivalent: "")
        let holder = NSMenuItem(title: "Move & Resize", action: nil, keyEquivalent: "")
        item.target = w
        sizes.autoenablesItems = false
        sizes.addItem(item)
        holder.submenu = sizes
        menu.addItem(holder)
        defer { menu.removeItem(holder) }
        w.isMainForMenus = true
        sizes.performActionForItem(at: 0)
        try await wait("not resized") { w.frame.height > 500 }
        try await wait("still has the flag") { !w.styleMask.contains(.resizable) }
        w.close()
    }

    @Test func collapsedAndPopUpWindowsAreNotTiled() async throws {
        let w = try await tileable()
        w.setShaded(true)
        w.allowTiling()
        #expect(!w.styleMask.contains(.resizable))
        w.setShaded(false)
        w.allowTiling()
        #expect(w.styleMask.contains(.resizable))
        w.setShaded(true)
        #expect(!w.styleMask.contains(.resizable))
        w.setShaded(false)
        w.allowTiling()
        w.becomePopUp(PopUpPlace(tabX: 60, bottom: bottom, content: CGSize(width: 388, height: 270), isOpen: true))
        #expect(!w.styleMask.contains(.resizable))
        w.close()
    }
}

private final class KeyWindow: ClassicWindow {
    var wasMadeKey = false
    override func makeKey() { wasMadeKey = true }
}
