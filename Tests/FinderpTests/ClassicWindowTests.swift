import AppKit
import Testing
@testable import Finderp
import FinderpSkin

@MainActor @Suite struct ClassicWindowTests {
    func window(_ frame: CGRect = CGRect(x: 100, y: 100, width: 400, height: 300)) -> ClassicWindow {
        _ = NSApplication.shared
        let w = ClassicWindow(frame: frame, content: NSView(), appearance: SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!))
        w.isReleasedWhenClosed = false
        return w
    }

    @Test func shadingCollapsesToTheTitleBarAndBack() {
        let w = window(), before = w.frame
        w.setShaded(true)
        #expect(w.isShaded)
        #expect(w.frame.maxY == before.maxY)
        #expect(w.frame.height == w.shadedHeight)
        #expect(w.expandedFrame == before)
        w.setShaded(false)
        #expect(w.frame == before)
    }
    @Test func shadedWindowThatMovedExpandsWhereItIs() {
        let w = window()
        w.setShaded(true)
        w.setFrameOrigin(NSPoint(x: 30, y: 500))
        w.setShaded(false)
        #expect(w.frame.minX == 30)
        #expect(w.frame.size == CGSize(width: 400, height: 300))
        #expect(w.frame.maxY == 500 + w.shadedHeight)
    }
    @Test func shadedWindowCannotBeResized() {
        let w = window()
        #expect(w.styleMask.contains(.resizable))
        w.setShaded(true)
        #expect(!w.styleMask.contains(.resizable))
        w.setShaded(false)
        #expect(w.styleMask.contains(.resizable))
    }
    @Test func behavesLikeAnOrdinaryWindow() {
        let w = window()
        #expect(w.canBecomeKey && w.canBecomeMain)
        #expect(w.accessibilitySubrole() == .standardWindow)
        w.orderFront(nil)
        w.performClose(nil)
        #expect(!w.isVisible)
    }
    @Test func zoomTogglesBetweenTwoFrames() {
        let w = window(), before = w.frame
        w.idealContentSize = { CGSize(width: 250, height: 180) }
        w.performZoom(nil)
        let zoomed = w.frame
        #expect(zoomed != before)
        w.performZoom(nil)
        #expect(w.frame == before)
    }
    @Test func windowsThatWereNeverActiveHaveNoBoxes() throws {
        let boxes = try #require(window().contentView).subviews.compactMap { $0 as? TitleBarBoxView }
        #expect(boxes.count == 3)
        #expect(boxes.allSatisfy { $0.isHidden })
    }
    @Test func settingsHaveEveryPane() throws {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!
        let c = SettingsWindowController(look: SkinAppearance(defaults: defaults), preferences: Preferences(defaults: defaults))
        let tabs = try #require(c.window?.contentViewController as? NSTabViewController)
        #expect(tabs.tabViewItems.map(\.label) == ["General", "Views", "Fonts"])
        for (i, item) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex = i
            let pane = try #require(item.viewController as? SettingsPane)
            pane.view.layoutSubtreeIfNeeded()
            #expect(pane.view.bounds.insetBy(dx: 12, dy: 12).contains(pane.grid.frame))
            #expect(abs(pane.view.bounds.height - pane.view.fittingSize.height) < 1)
        }
    }
    @Test func preferencesAreSaved() {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!
        let a = Preferences(defaults: defaults)
        #expect(a.newWindowFolder.path == URL.homeDirectory.path)
        #expect(a.columns == [.modified, .size, .kind])
        a.newWindowFolder = URL(fileURLWithPath: "/Applications")
        a.gridSpacing = .tight
        a.usesRelativeDates = false
        a.columns = [.created]
        let b = Preferences(defaults: defaults)
        #expect(b.newWindowFolder.path == "/Applications")
        #expect(b.gridSpacing == .tight && !b.usesRelativeDates && b.columns == [.created])
    }
    @Test func contentFitsInsideTheBorder() {
        let w = window()
        let content = w.contentArea
        #expect(content.minY == PlatinumSkin().metrics.titleBarHeight)
        #expect(content.maxX < w.frame.width && content.minX > 0)
    }
}
