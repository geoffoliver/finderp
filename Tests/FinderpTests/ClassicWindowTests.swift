import AppKit
import Testing
@testable import Finderp
import FinderpSkin

extension WindowTests { @MainActor @Suite struct ClassicWindowTests {
    func window(_ frame: CGRect = CGRect(x: 100, y: 100, width: 400, height: 300)) -> ScriptedWindow {
        _ = NSApplication.shared
        let w = ScriptedWindow(frame: frame, content: NSView(), appearance: SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!))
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
        #expect(w.isResizable)
        w.setShaded(true)
        #expect(!w.isResizable)
        w.setShaded(false)
        #expect(w.isResizable)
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
        #expect(tabs.tabViewItems.map(\.label) == ["General", "Views", "Appearance"])
        for (i, item) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex = i
            let pane = try #require(item.viewController as? SettingsPane)
            pane.view.layoutSubtreeIfNeeded()
            #expect(pane.view.bounds.insetBy(dx: 12, dy: 12).contains(pane.grid.frame))
            #expect(abs(pane.view.bounds.height - pane.view.fittingSize.height) < 1)
        }
    }
    /// Controls are wider in some versions of macOS, and with some fonts.
    @Test func aSettingsPaneGrowsToFitItsRows() {
        final class Wide: SettingsPane {
            override func build() { row("Wide:", [NSTextField(labelWithString: String(repeating: "wide ", count: 30))]) }
        }
        let pane = Wide(), window = NSWindow(contentViewController: pane)
        defer { window.close() }
        window.isReleasedWhenClosed = false
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.grid.frame.width > 520 && pane.view.bounds.insetBy(dx: 19, dy: 19).contains(pane.grid.frame))
        #expect(pane.preferredContentSize.width == pane.view.fittingSize.width)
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
    /// macOS keeps the corners of a resizable window for itself, which used to
    /// cover the top half of each box.
    @Test(arguments: TitleBarBox.allCases) func boxesCanBeClickedAllTheWayToTheirEdges(kind: TitleBarBox) throws {
        for corner in 0..<4 {
            let w = window()
            w.idealContentSize = { CGSize(width: 250, height: 180) }
            w.orderFront(nil)
            w.contentView?.layoutSubtreeIfNeeded()
            let before = w.frame
            let box = try #require(w.contentView?.subviews.compactMap { $0 as? TitleBarBoxView }.first { $0.kind == kind })
            box.isHidden = false
            let point = box.convert(CGPoint(x: corner % 2 == 0 ? 1 : 12, y: corner < 2 ? 1 : 12), to: nil)
            try w.press(point)
            switch kind {
            case .close: #expect(!w.isVisible, "corner \(corner)")
            case .zoom: #expect(w.frame.size != before.size, "corner \(corner)")
            case .collapse: #expect(w.isShaded, "corner \(corner)")
            }
            w.close()
        }
    }
    /// Xounds chooses its sounds by these.
    @Test func accessibilityTellsTheBoxesApart() throws {
        let boxes = try #require(window().contentView).subviews.compactMap { $0 as? TitleBarBoxView }
        let found = Dictionary(uniqueKeysWithValues: boxes.map { ($0.kind, $0) })
        #expect(boxes.allSatisfy { $0.accessibilityRole() == .button })
        #expect(found[.close]?.accessibilitySubrole() == .closeButton)
        #expect(found[.zoom]?.accessibilitySubrole() == .zoomButton)
        #expect(found[.collapse]?.accessibilitySubrole() == .minimizeButton)
        #expect(found[.collapse]?.accessibilityLabel() == "Collapse")
    }
    @Test func sidesAndBottomResizeButTheTopDoesNot() {
        let w = window()
        let view = w.contentView as? ClassicFrameView
        #expect(view?.edges(at: CGPoint(x: 1, y: 150)) == .left)
        #expect(view?.edges(at: CGPoint(x: 396, y: 150)) == .right)
        #expect(view?.edges(at: CGPoint(x: 200, y: 296)) == .bottom)
        #expect(view?.edges(at: CGPoint(x: 1, y: 290)) == [.left, .bottom])
        #expect(view?.edges(at: CGPoint(x: 200, y: 150)) == [])
        for x in [1, 8, 200, 380, 396] { #expect(view?.edges(at: CGPoint(x: x, y: 1)) == []) }
        w.setShaded(true)
        #expect(view?.edges(at: CGPoint(x: 1, y: 22)) == [])
    }
} }
