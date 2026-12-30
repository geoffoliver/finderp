import AppKit
import FinderpCore
import FinderpSkin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let look: SkinAppearance
    private let preferences: Preferences
    private let store: WindowStateStore
    private let commands: FileCommands
    /// By path.
    private(set) var windows: [String: FolderWindowController] = [:]
    private var opening: Set<String> = []
    private var lastOrigin: CGPoint?
    /// Items to select in windows that are still opening.
    private var toSelect: [String: URL] = [:]
    private lazy var settings = SettingsWindowController(look: look, preferences: preferences)
    let springs = SpringFolders()
    private let progress: ProgressWindowController
    private lazy var goTo = GoToFolderController { [weak self] in await self?.go(to: $0) }

    init(store: WindowStateStore = WindowStateStore(file: WindowStateStore.defaultFile), commands: FileCommands = .shared,
         look: SkinAppearance = .shared, preferences: Preferences = .shared) {
        self.store = store
        self.commands = commands
        self.look = look
        self.preferences = preferences
        progress = ProgressWindowController(commands: commands)
        super.init()
        springs.close = { [weak self] in self?.windows[$0]?.window?.close() }
        NotificationCenter.default.addObserver(self, selector: #selector(filesChanged(_:)), name: .filesDidChange, object: commands)
    }

    func applicationWillFinishLaunching(_ notification: Notification) { NSApp.mainMenu = MainMenu.build() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if windows.isEmpty && opening.isEmpty { openFolder(preferences.newWindowFolder) }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && windows.isEmpty { openFolder(preferences.newWindowFolder) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { open($0) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard commands.mayQuit() else { return .terminateCancel }
        windows.values.forEach { $0.content.renamer.end(commit: true) }
        Task {
            // A name just typed starts its operation a moment from now.
            await Task.yield()
            await commands.finish()
            await store.flush()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Commands

    @objc func newWindow(_ sender: Any?) { openFolder(preferences.newWindowFolder) }
    @objc func goToPlace(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { openFolder(url) } }
    @objc func showSettings(_ sender: Any?) { settings.window?.makeKeyAndOrderFront(nil) }

    @objc func toggleHiddenFiles(_ sender: Any?) { preferences.showsHiddenFiles.toggle() }
    @objc func goToFolder(_ sender: Any?) { goTo.showWindow(sender) }
    // For when no window is open. Otherwise the window does it.
    @objc func undo(_ sender: Any?) { Task { await commands.undo() } }
    @objc func redo(_ sender: Any?) { Task { await commands.redo() } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleHiddenFiles(_:)): item.state = preferences.showsHiddenFiles ? .on : .off
        case #selector(undo(_:)):
            item.title = commands.undoTitle ?? "Undo"
            return commands.canUndo
        case #selector(redo(_:)):
            item.title = commands.redoTitle ?? "Redo"
            return commands.canRedo
        default: break
        }
        return true
    }

    /// Opens a typed path, or shows it in its folder. Returns what was wrong if it cannot.
    func go(to typed: String) async -> String? {
        let front = (NSApp.mainWindow?.windowController as? FolderWindowController)?.folder
        do {
            switch try await TypedPath.resolve(typed, from: front ?? .homeDirectory) {
            case .folder(let folder): openFolder(folder)
            case .item(let item): if let folder = FolderPath.enclosing(item) { openFolder(folder, select: item) }
            }
            return nil
        } catch { return error.localizedDescription }
    }

    // MARK: Following changes

    @objc private func filesChanged(_ notification: Notification) {
        guard let change = FileCommands.Change(notification) else { return }
        for item in change.relocations {
            let old = item.old.standardizedFileURL.path
            // Saved places go first, so the windows' own are not lost under them.
            let saved = item.new.map { [store] new in Task { await store.relocate(item.old, to: new) } }
            for (id, controller) in windows where id == old || id.hasPrefix(old + "/") {
                guard let new = item.new else { controller.window?.close(); continue }
                follow(controller, id: id, to: URL(fileURLWithPath: new.standardizedFileURL.path + id.dropFirst(old.count), isDirectory: true), after: saved)
            }
        }
    }

    /// Replaces a window with one for the folder's new place, looking the same.
    private func follow(_ controller: FolderWindowController, id: String, to folder: URL, after saved: Task<Void, Never>?) {
        guard let window = controller.window, let state = controller.state else { return }
        let isKey = window.isKeyWindow
        let key = Task {
            await saved?.value
            return await FolderKey.resolveAsync(folder)
        }
        controller.onStateChange = nil
        controller.onClose = nil
        windows[id] = nil
        let new = make(folder, state: state, key: key)
        if window.isMiniaturized { new.window?.miniaturize(nil) } else { new.window?.order(.above, relativeTo: window.windowNumber) }
        if isKey { new.window?.makeKey() }
        window.close()
    }

    // MARK: Opening

    private func open(_ items: [FileItem]) {
        if items.count > 10 {
            let alert = NSAlert()
            alert.messageText = "Open \(items.count) items?"
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for item in items { open(item.url, from: iconFrame(of: item.url)) }
    }

    private func open(_ url: URL, from icon: CGRect? = nil) {
        Task {
            do {
                switch try await ItemOpener.resolve(url) {
                case .folder(let folder): openFolder(folder, from: icon)
                case .launch(let file): _ = try await NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration())
                }
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "“\(url.nameWithoutDisk)” can’t be opened."
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    /// Where an item's icon is showing in its parent folder's window, if it is.
    private func iconFrame(of url: URL) -> CGRect? {
        FolderPath.enclosing(url).flatMap { windows[$0.path]?.iconFrame(for: url) }
    }

    /// `icon` is where the window should appear to come from.
    func openFolder(_ folder: URL, from icon: CGRect? = nil, select item: URL? = nil, isSpring: Bool = false) {
        let id = folder.standardizedFileURL.path
        if let existing = windows[id] {
            if let item {
                (existing.window as? ClassicWindow)?.setShaded(false)
                existing.select([item])
            }
            existing.window?.deminiaturize(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        if let item { toSelect[id] = item }
        guard opening.insert(id).inserted else { return }
        Task {
            let key = Task { await FolderKey.resolveAsync(folder) }
            // A slow server must not hold the window back.
            let known = await first(within: .milliseconds(500)) { await key.value }
            var state: FolderViewState?
            if let known { state = await store.state(for: known) }
            opening.remove(id)
            // The drag may have gone elsewhere or ended meanwhile.
            if isSpring, !springs.open.contains(id) { return }
            show(folder, id: id, state: state, key: key, icon: icon ?? iconFrame(of: folder), isSpring: isSpring)
        }
    }

    /// Opens a folder during a drag, until the drag goes elsewhere or ends.
    private func spring(_ folder: URL) {
        let id = folder.standardizedFileURL.path
        if let existing = windows[id] {
            existing.window?.orderFrontRegardless()
        } else if !opening.contains(id) {
            springs.add(id)
            openFolder(folder, isSpring: true)
        }
    }

    private func show(_ folder: URL, id: String, state: FolderViewState?, key: Task<FolderKey?, Never>, icon: CGRect?, isSpring: Bool) {
        var state = state ?? FolderViewState(frame: nextFrame())
        state.frame = WindowGeometry.reachable(state.frame, titleHeight: look.skin.metrics.titleBarHeight, screens: NSScreen.screens.map(\.visibleFrame))
        let item = toSelect.removeValue(forKey: id)
        if item != nil || isSpring { state.isShaded = false }
        let controller = make(folder, state: state, key: key)
        if let item { controller.select([item]) }
        lastOrigin = CGPoint(x: state.frame.minX, y: state.frame.maxY)
        ZoomRects.run(icon: icon, window: state.frame) { [weak self, weak controller] in
            guard isSpring else { controller?.window?.makeKeyAndOrderFront(nil); return }
            // The drag may be from another app, which stays the active one.
            if self?.windows[id] === controller { controller?.window?.orderFrontRegardless() }
        }
    }

    /// Makes a window without showing it.
    private func make(_ folder: URL, state: FolderViewState, key: Task<FolderKey?, Never>) -> FolderWindowController {
        let id = folder.standardizedFileURL.path
        let controller = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands)
        controller.onOpen = { [weak self] in self?.open($0) }
        controller.onOpenFolder = { [weak self] in self?.openFolder($0) }
        controller.onSpring = { [weak self] in self?.spring($0) }
        controller.onDragEnter = { [weak self] in self?.springs.entered(id) }
        controller.onReceive = { [weak self] in self?.springs.dropped(on: id) }
        controller.onClose = { [weak self, weak controller] in
            guard let self else { return }
            springs.remove(id)
            windows[id] = nil
            if let frame = controller?.window?.frame, let icon = iconFrame(of: folder) { ZoomRects.run(icon: icon, window: frame, closing: true) {} }
        }
        controller.onStateChange = { [store] new in
            Task { if let key = await key.value { await store.set(new, for: key) } }
        }
        windows[id] = controller
        return controller
    }

    /// New windows step down and to the right of the last one.
    private func nextFrame() -> CGRect {
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let size = CGSize(width: 556, height: 396)
        var corner = lastOrigin.map { CGPoint(x: $0.x + 22, y: $0.y - 22) } ?? CGPoint(x: screen.minX + 80, y: screen.maxY - 60)
        if corner.x + size.width > screen.maxX || corner.y - size.height < screen.minY { corner = CGPoint(x: screen.minX + 80, y: screen.maxY - 60) }
        return CGRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height)
    }
}

extension AppDelegate: NSMenuItemValidation {}

/// The result of `work`, or nil if it takes longer than `limit`. The work is not cancelled.
@MainActor
func first<T: Sendable>(within limit: Duration, _ work: @escaping @Sendable () async -> T?) async -> T? {
    let (stream, continuation) = AsyncStream<T?>.makeStream()
    Task { continuation.yield(await work()) }
    Task {
        try? await Task.sleep(for: limit)
        continuation.yield(nil)
    }
    for await value in stream { return value }
    return nil
}
