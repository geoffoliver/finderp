import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore
import FinderpSkin

/// Changing the skin while windows are open.
extension WindowTests { @MainActor @Suite(.serialized) final class SkinSwitchTests {
    let look = SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    let preferences = Preferences(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    let folder: URL
    var open: [NSWindow] = []

    init() throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        for name in ["Alpha", "Beta", "Gamma/Inside"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        for i in 0..<30 { try Data(count: 10).write(to: folder.appendingPathComponent("File \(i).txt")) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func finish() { open.forEach { $0.close() } }
    func all<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
    func show(_ mode: ViewMode) async throws -> FolderWindowController {
        var state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode)
        state.expandedFolders = ["Gamma"]
        let window = ActiveWindow(frame: state.frame, content: NSView(), appearance: look)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, takingOver: window)
        open.append(window)
        window.orderFront(nil)
        for _ in 0..<500 where c.tree.root.phase != .loaded || c.tree.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    @Test func theSkinIsRememberedWithItsOwnFonts() {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!, a = SkinAppearance(defaults: defaults)
        #expect(a.skin.id == "platinum" && SkinAppearance.skins.map(\.name) == ["Platinum", "System 7"])
        a.setChoice(FontChoice(family: "Monaco", size: 14, smooth: false), for: .views)
        a.choose("system7")
        #expect(a.skin.id == "system7" && a.choice(for: .views) == nil && a.font(.views).font.pointSize == 9)
        let b = SkinAppearance(defaults: defaults)
        #expect(b.skin.id == "system7")
        b.choose("platinum")
        #expect(b.font(.views).family == "Monaco")
        defaults.set("nonsense", forKey: "skin")
        #expect(SkinAppearance(defaults: defaults).skin.id == "platinum")
    }

    @Test(arguments: [ViewMode.icons, .smallIcons, .list]) func openWindowsChangeAtOnce(_ mode: ViewMode) async throws {
        let c = try await show(mode), window = try #require(c.window as? ClassicWindow), frame = window.frame
        let chosen = folder.appendingPathComponent("Beta")
        c.content.selectedURLs = Set(c.tree.visibleNodes.compactMap(\.item).filter { $0.url.lastPathComponent == chosen.lastPathComponent }.map(\.url))
        #expect(c.content.selectedURLs.count == 1)
        for id in ["system7", "platinum", "system7"] {
            look.choose(id)
            window.contentView?.layoutSubtreeIfNeeded()
            let m = look.skin.metrics
            #expect(window.frame == frame && c.content.selectedURLs.map(\.lastPathComponent) == ["Beta"])
            #expect(window.contentArea.minY == m.titleBarHeight && window.contentArea.minX == m.border)
            let container = try #require(all(FolderContainerView.self, in: window.contentView).first)
            #expect(container.frame == window.contentArea)
            #expect(container.contentView?.frame.minY == m.infoBarHeight - (mode == .list ? 1 : 0))
            let boxes = all(TitleBarBoxView.self, in: window.contentView)
            #expect(Set(boxes.filter { !$0.isHidden }.map(\.kind)) == Set(look.skin.boxes))
            #expect(boxes.filter { !$0.isHidden }.allSatisfy { $0.frame.width == m.boxSize })
            let scroll = try #require(all(SkinnedScrollView.self, in: window.contentView).first)
            #expect(scroll.backgroundColor == (mode == .list ? look.skin.palette.list : look.skin.palette.content))
            if mode == .list {
                let table = try #require(all(ListOutlineView.self, in: scroll).first)
                #expect(table.rowHeight == m.list.rowHeight && table.backgroundColor == look.skin.palette.list)
                #expect(all(SortButtonView.self, in: scroll).allSatisfy { $0.isAccessibilityElement() == look.skin.hasSortButton })
            }
            try expectEdges(of: window, "\(id), \(mode)")
            try await WindowTests.snapshot(c, "\(id)-\(mode)")
        }
        finish()
    }

    /// The shadow is unbroken, so nothing inside has painted over the window's edge.
    func expectEdges(of window: NSWindow, _ what: Comment) throws {
        let view = try #require(window.contentView), rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let right = rep.pixelsWide - 1, bottom = rep.pixelsHigh - 1
        func isDark(_ x: Int, _ y: Int) -> Bool { (rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) < 0.1 }
        #expect(stride(from: 20, to: bottom, by: 10).allSatisfy { isDark(right, $0) }, what)
        #expect(stride(from: 20, to: right, by: 10).allSatisfy { isDark($0, bottom) }, what)
    }

    @Test func collapsedWindowsStayCollapsed() async throws {
        let c = try await show(.icons), window = try #require(c.window as? ClassicWindow), before = window.frame
        window.setShaded(true)
        look.choose("system7")
        #expect(window.isShaded && window.frame.height == window.shadedHeight && window.frame.maxY == before.maxY)
        window.setShaded(false)
        #expect(window.frame == before)
        finish()
    }

    /// The boxes sit where they do in the captures.
    @Test func boxesAreWhereSystem7PutThem() {
        look.choose("system7")
        let window = ActiveWindow(frame: CGRect(x: 100, y: 100, width: 408, height: 265), content: NSView(), appearance: look)
        window.contentView?.layoutSubtreeIfNeeded()
        let boxes = Dictionary(uniqueKeysWithValues: all(TitleBarBoxView.self, in: window.contentView).map { ($0.kind, $0) })
        #expect(boxes[.close]?.frame == CGRect(x: 9, y: 4, width: 11, height: 11))
        #expect(boxes[.zoom]?.frame == CGRect(x: 387, y: 4, width: 11, height: 11))
        #expect(boxes[.collapse]?.isHidden == true)
    }

    @Test func eachArrowScrollsItsOwnWay() throws {
        final class Tall: NSView { override var isFlipped: Bool { true } }
        look.choose("system7")
        let scroll = SkinnedScrollView(document: Tall(frame: CGRect(x: 0, y: 0, width: 200, height: 3000)), look: look)
        let window = ScriptedWindow(frame: CGRect(x: 150, y: 150, width: 300, height: 400), content: scroll, appearance: look)
        open.append(window)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let bar = try #require(scroll.verticalScroller)
        func press(_ y: CGFloat, dragTo end: CGFloat? = nil) throws {
            try window.press(bar.convert(CGPoint(x: 8, y: y), to: nil), dragTo: end.map { bar.convert(CGPoint(x: 8, y: $0), to: nil) })
        }
        var offset: CGFloat { scroll.contentView.bounds.minY }
        try press(bar.bounds.height - 5)
        let down = offset
        #expect(down > 0)
        try press(5)
        #expect(offset < down)
        // The box is just past the first arrow, and stops just before the last one.
        try press(20, dragTo: 1000)
        #expect(offset == 3000 - scroll.contentView.bounds.height)
        try press(bar.bounds.height - 20, dragTo: 0)
        #expect(offset == 0)
        finish()
    }

    @Test func theSkinCanBeChosenInSettings() throws {
        let pane = AppearanceSettings(look)
        _ = pane.view
        #expect(pane.skin.itemTitles == ["Platinum", "System 7"] && pane.skin.indexOfSelectedItem == 0)
        pane.skin.selectItem(at: 1)
        pane.skin.sendAction(pane.skin.action, to: pane.skin.target)
        #expect(look.skin.id == "system7")
        look.choose("platinum")
        #expect(pane.skin.indexOfSelectedItem == 0)
    }

    @Test func theStripKnowsHowMuchIsUsed() async throws {
        let c = try await show(.icons), view = c.window?.contentView
        let container = try #require(all(FolderContainerView.self, in: view).first)
        for _ in 0..<500 where container.space == nil { try await Task.sleep(for: .milliseconds(10)) }
        let space = try #require(container.space), text = container.stripText
        #expect(space.available > 0 && (space.used ?? 0) > 0)
        #expect(text.status == "33 items" && text.used?.hasSuffix(" in disk") == true && text.available?.hasSuffix(" available") == true && text.note == nil)
        finish()
    }
} }
