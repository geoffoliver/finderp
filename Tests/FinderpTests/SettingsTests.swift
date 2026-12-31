import AppKit
import Testing
@testable import Finderp
import FinderpCore

extension WindowTests { @MainActor @Suite(.serialized) final class SettingsTests {
    let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!
    let look = SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
    lazy var preferences = Preferences(defaults: defaults)
    let folder: URL
    var open: [FolderWindowController] = []

    init() throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = folder.appendingPathComponent("Letter.txt")
        try Data(count: 10).write(to: file)
        var values = URLResourceValues()
        values.hasHiddenExtension = true
        try file.setResourceValues(values)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func show(_ mode: ViewMode) async throws -> FolderWindowController {
        let state = FolderViewState(frame: CGRect(x: 120, y: 200, width: 520, height: 320), viewMode: mode)
        let c = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences)
        open.append(c)
        c.window?.orderFront(nil)
        for _ in 0..<500 where labels(c).isEmpty {
            c.window?.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        return c
    }
    func finish() { open.forEach { $0.window?.close() } }

    func all<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
    }
    func first<T: NSView>(_ type: T.Type, _ c: FolderWindowController) -> T? { all(type, in: c.window?.contentView).first }
    /// The names a window shows.
    func labels(_ c: FolderWindowController) -> [String] {
        let content = c.window?.contentView
        return all(IconCellView.self, in: content).compactMap { $0.accessibilityLabel() }
            + all(ListCellView.self, in: content).filter { $0.iconBox != nil }.compactMap { $0.accessibilityValue() as? String }
    }

    @Test(arguments: [ViewMode.icons, .list]) func extensionsCanAlwaysBeShown(_ mode: ViewMode) async throws {
        let c = try await show(mode), hidden = try FileItem(url: folder.appendingPathComponent("Letter.txt")).name
        #expect(labels(c) == [hidden])
        preferences.showsExtensions = true
        c.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(labels(c) == ["Letter.txt"])
        finish()
    }

    @Test func iconsCanBeLarger() async throws {
        let c = try await show(.icons), url = folder.appendingPathComponent("Letter.txt")
        #expect(c.iconFrame(for: url)?.size == CGSize(width: 32, height: 32))
        let small = try #require(first(IconCellView.self, c)).frame.size
        #expect(small == CGSize(width: 128, height: 64))
        preferences.iconSize = 64
        c.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(c.iconFrame(for: url)?.size == CGSize(width: 64, height: 64))
        let cell = try #require(first(IconCellView.self, c)), box = try #require(cell.contentBox)
        #expect(cell.frame.width == 160 && cell.frame.height == 96)
        #expect(cell.bounds.contains(box) && box.height > 64)
        // The name is below the icon, both to click and to edit.
        #expect(cell.isName(at: CGPoint(x: cell.bounds.midX, y: 72)) && !cell.isName(at: CGPoint(x: cell.bounds.midX, y: 40)))
        c.content.beginRenaming(try #require(c.tree.root.items.first).url, typed: nil)
        let editor = try #require(first(NameEditor.self, c))
        #expect(editor.place.minY == cell.frame.minY + 68)
        c.content.renamer.end(commit: false)
        try await WindowTests.snapshot(c, "large-icons")
        finish()
    }

    @Test func doubleClickingTheTitleCollapsesUnlessTurnedOff() async throws {
        let c = try await show(.icons), window = try #require(c.window as? ClassicWindow), title = CGPoint(x: 120, y: window.frame.height - 8)
        func doubleClick() throws {
            window.sendEvent(try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: title, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)))
        }
        preferences.collapsesOnDoubleClick = false
        try doubleClick()
        #expect(!window.isShaded)
        preferences.collapsesOnDoubleClick = true
        try doubleClick()
        #expect(window.isShaded)
        finish()
    }

    /// The text in a list's Size column.
    func sizes(_ c: FolderWindowController) -> [String] {
        all(ListCellView.self, in: c.window?.contentView).filter { $0.identifier?.rawValue == SortKey.size.rawValue }.compactMap { $0.accessibilityValue() as? String }
    }
    func wait(_ what: Comment, _ c: FolderWindowController, _ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            c.window?.contentView?.layoutSubtreeIfNeeded()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record(what)
    }

    @Test func listsCanShowWhatFoldersHold() async throws {
        let box = folder.appendingPathComponent("Box/Inner"), bytes = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        try Data(count: 5000).write(to: box.appendingPathComponent("x"))
        let c = try await show(.list)
        try await wait("no rows", c) { sizes(c) == ["—", bytes(10)] }
        preferences.calculatesFolderSizes = true
        try await wait("no size", c) { sizes(c) == [bytes(5000), bytes(10)] }
        try await WindowTests.snapshot(c, "folder-sizes")
        preferences.calculatesFolderSizes = false
        try await wait("still there", c) { sizes(c) == ["—", bytes(10)] }
        finish()
    }

    @Test func foldersAreOnlyMeasuredWhereSizesShow() async throws {
        preferences.calculatesFolderSizes = true
        let c = try await show(.icons)
        #expect(!c.tree.sizesFolders)
        c.viewAsList(nil)
        #expect(c.tree.sizesFolders)
        preferences.columns = [.kind]
        #expect(!c.tree.sizesFolders)
        preferences.columns = [.size]
        #expect(c.tree.sizesFolders)
        c.viewAsIcons(nil)
        #expect(!c.tree.sizesFolders)
        finish()
        let list = try await show(.list)
        #expect(list.tree.sizesFolders)
        finish()
    }

    @Test func choicesInSettingsAreRemembered() throws {
        let general = GeneralSettings(preferences), views = ViewSettings(preferences)
        _ = general.view
        _ = views.view
        #expect(general.collapses.state == .on && general.extensions.state == .off && views.iconSize.titleOfSelectedItem == "Standard")
        for box in [general.collapses, general.extensions] {
            box.state = box.state == .on ? .off : .on
            box.sendAction(box.action, to: box.target)
        }
        #expect(views.sizes.state == .off)
        views.sizes.performClick(nil)
        views.iconSize.selectItem(withTitle: "Large")
        views.iconSize.sendAction(views.iconSize.action, to: views.iconSize.target)
        let again = Preferences(defaults: defaults)
        #expect(!again.collapsesOnDoubleClick && again.showsExtensions && again.calculatesFolderSizes && again.iconSize == 64)
    }

    @Test func aDamagedIconSizeIsIgnored() {
        defaults.set(-5, forKey: "iconSize")
        #expect(preferences.iconSize == 32)
    }
} }
