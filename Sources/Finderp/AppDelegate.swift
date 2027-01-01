import AppKit
import FinderpCore
import FinderpSkin
import Quartz
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let look: SkinAppearance
    private let preferences: Preferences
    private let store: WindowStateStore
    private let commands: FileCommands
    private let connector: ServerConnector
    private let browser: ServerBrowser
    /// Tests give one that knows of pretend servers.
    private let loader: DirectoryLoader?
    private let diskAccess: DiskAccess
    private let updates: Updates?
    /// Shown at the start, before any folder is read.
    private(set) var accessRequest: DiskAccessController?
    /// By path.
    private(set) var windows: [String: FolderWindowController] = [:]
    private var opening: Set<String> = []
    private var lastOrigin: CGPoint?
    /// The folder last chosen for each window that is about to show another.
    private var turning: [ObjectIdentifier: String] = [:]
    /// Items to select in windows that are still opening.
    private var toSelect: [String: [URL]] = [:]
    private lazy var settings = SettingsWindowController(look: look, preferences: preferences, diskAccess: diskAccess, updates: updates)
    let springs = SpringFolders()
    private let progress: ProgressWindowController
    private lazy var goTo = GoToFolderController { [weak self] in await self?.go(to: $0) }
    private lazy var servers = ServerWindowController(connector: connector, browser: browser, preferences: preferences) { [weak self] places in
        places.forEach { self?.openFolder($0, in: places.count == 1 ? self?.reusableWindow : nil) }
    }

    private lazy var finder = {
        let finder = FindWindowController(searcher: FileSearcher(), look: look, preferences: preferences, commands: commands)
        finder.onOpen = { [weak self] in self?.open($0, in: self?.reusableWindow) }
        finder.onShow = { [weak self] in self?.showFound($0) }
        finder.onInfo = { [weak self] in self?.showInfo($0) }
        return finder
    }()

    init(store: WindowStateStore = WindowStateStore(file: WindowStateStore.defaultFile), commands: FileCommands = .shared,
         look: SkinAppearance = .shared, preferences: Preferences = .shared, connector: ServerConnector = .none, browser: ServerBrowser = .none,
         loader: DirectoryLoader? = nil, diskAccess: DiskAccess = .granted, updates: Updates? = nil) {
        self.store = store
        self.commands = commands
        self.look = look
        self.preferences = preferences
        self.connector = connector
        self.browser = browser
        self.loader = loader
        self.diskAccess = diskAccess
        self.updates = updates
        progress = ProgressWindowController(commands: commands)
        super.init()
        springs.close = { [weak self] in
            guard let controller = self?.windows[$0] else { return }
            // A pop-up window goes back to its tab.
            if controller.isPopUp { controller.closeToTab() } else { controller.window?.close() }
        }
        springs.hasLeft = { [weak self] in
            guard let window = self?.windows[$0]?.window as? ClassicWindow, window.popUp?.isOpen == true else { return false }
            return !window.frame.insetBy(dx: -2, dy: -2).contains(window.mouseLocation())
        }
        NotificationCenter.default.addObserver(self, selector: #selector(filesChanged(_:)), name: .filesDidChange, object: commands)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(diskGone(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(diskCame(_:)), name: NSWorkspace.didMountNotification, object: nil)
    }

    func applicationWillFinishLaunching(_ notification: Notification) { NSApp.mainMenu = MainMenu.build(canUpdate: updates != nil) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        start()
        NSApp.activate()
    }

    /// Opening folders makes macOS ask about each place in turn, so access to
    /// all of them is asked for first.
    func start() {
        guard !preferences.declinedDiskAccess, !diskAccess.isOn() else { return restoreWindows() }
        let request = DiskAccessController(access: diskAccess) { [weak self] declined in
            guard let self else { return }
            accessRequest = nil
            // Quitting closes the window too, which is not an answer.
            guard !isQuitting else { return }
            if declined { preferences.declinedDiskAccess = true }
            restoreWindows()
        }
        accessRequest = request
        request.window?.makeKeyAndOrderFront(nil)
    }

    /// macOS closes every window after this, which must not empty the list.
    func applicationWillTerminate(_ notification: Notification) {
        listWindows()
        isQuitting = true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && windows.isEmpty { openFolder(preferences.newWindowFolder) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if hasRestored { receive(urls) } else { handed += urls }
    }

    /// Opens folders and shows anything else in its folder. These come from the
    /// `finderp` command, which should never start other apps.
    private func receive(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // All looked at together, as each may have to wait for a server.
        let found = urls.map { url in (url, Task { try await ItemOpener.resolve(url) }) }
        Task {
            var folders: [URL] = [], items: [String: [URL]] = [:], missing: [(URL, any Error)] = []
            func add(_ folder: URL) { if !folders.contains(where: { $0.path == folder.path }) { folders.append(folder) } }
            for (url, target) in found {
                do {
                    if case .folder(let folder) = try await target.value { add(folder.standardizedFileURL); continue }
                } catch OpenError.missing(let name) {
                    missing.append((url, OpenError.missing(name: name)))
                    continue
                } catch {}
                // An alias that leads nowhere can still be shown.
                guard let folder = FolderPath.enclosing(url) else { continue }
                add(folder)
                items[folder.path, default: []].append(url)
            }
            if Self.agrees(toOpen: folders.count, "windows") {
                for folder in folders { openFolder(folder, select: items[folder.path] ?? []) }
            }
            for (url, error) in missing { Self.explain(url.nameWithoutDisk, error) }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard commands.mayQuit() else { return .terminateCancel }
        windows.values.forEach { $0.content.renamer.end(commit: true) }
        Task {
            // A name just typed starts its operation a moment from now.
            await Task.yield()
            let quits = await commands.finish(patience: .seconds(10))
            await store.flush()
            NSApp.reply(toApplicationShouldTerminate: quits)
        }
        return .terminateLater
    }

    // MARK: Commands

    @objc func newWindow(_ sender: Any?) { openFolder(preferences.newWindowFolder) }
    @objc func goToPlace(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { openFolder(url, in: reusableWindow) } }
    @objc func checkForUpdates(_ sender: Any?) { updates?.check() }
    @objc func showSettings(_ sender: Any?) { settings.window?.makeKeyAndOrderFront(nil) }

    @objc func toggleHiddenFiles(_ sender: Any?) { preferences.showsHiddenFiles.toggle() }
    @objc func goToFolder(_ sender: Any?) { goTo.showWindow(sender) }
    @objc func connectToServer(_ sender: Any?) { servers.showWindow(sender) }
    @objc func find(_ sender: Any?) { finder.show(from: (NSApp.mainWindow?.windowController as? FolderWindowController)?.folder) }
    /// Shows an item in its folder.
    func showFound(_ item: FileItem) { openFolder(DirectoryLoader.shownFolder(for: item.url.deletingLastPathComponent()), in: reusableWindow, select: [item.url]) }
    @objc func emptyTrash(_ sender: Any?) { Task { await commands.emptyTrash() } }
    // For when no window is open. Otherwise the window does it.
    @objc func undo(_ sender: Any?) { Task { await commands.undo() } }
    @objc func redo(_ sender: Any?) { Task { await commands.redo() } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleHiddenFiles(_:)): item.state = preferences.showsHiddenFiles ? .on : .off
        case #selector(emptyTrash(_:)): return commands.canEmptyTrash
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
            case .folder(let folder): openFolder(folder, in: reusableWindow)
            case .item(let item): if let folder = FolderPath.enclosing(item) { openFolder(folder, in: reusableWindow, select: [item]) }
            }
            return nil
        } catch { return error.localizedDescription }
    }

    // MARK: Following changes

    @objc private func filesChanged(_ notification: Notification) {
        guard let change = FileCommands.Change(notification) else { return }
        if change.emptiedTrash {
            for controller in windows.values {
                for place in controller.history.places where commands.trash.contains(place) && !commands.trash.isTrash(place) { controller.history.relocate(place, to: nil) }
            }
            for controller in Array(windows.values) where commands.trash.contains(controller.folder) && !commands.trash.isTrash(controller.folder) { controller.window?.close() }
        }
        for item in change.relocations {
            let old = item.old.standardizedFileURL.path
            windows.values.forEach { $0.history.relocate(item.old, to: item.new) }
            // Saved places go first, so the windows' own are not lost under them.
            let saved = item.new.map { [store] new in Task { await store.relocate(item.old, to: new) } }
            for (id, controller) in windows where id == old || id.hasPrefix(old + "/") {
                guard let new = item.new else { controller.window?.close(); continue }
                follow(controller, id: id, to: URL(fileURLWithPath: new.standardizedFileURL.path + id.dropFirst(old.count), isDirectory: true), after: saved)
            }
        }
    }

    private static func disk(_ notification: Notification) -> URL? { (notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.standardizedFileURL }

    /// Windows on a server that came back show it again.
    @objc private func diskCame(_ notification: Notification) {
        guard let disk = Self.disk(notification) else { return }
        commands.diskAppeared(disk)
        for controller in windows.values where controller.isOnServer(disk) { controller.tree.reload() }
    }

    /// Closes the windows of a disk that was ejected or taken away. Those on a
    /// server that was lost stay, and offer to connect again.
    @objc private func diskGone(_ notification: Notification) {
        guard let url = Self.disk(notification), url.path != "/" else { return }
        let disk = url.path, wasEjected = commands.wasEjected(url)
        if wasEjected { windows.values.forEach { $0.history.relocate(url, to: nil) } }
        for (id, controller) in windows where id == disk || id.hasPrefix(disk + "/") {
            if !wasEjected, controller.isOnServer(url) { controller.tree.reload() } else { controller.window?.close() }
        }
    }

    /// Shows the folder at its new place in the same window, looking the same.
    private func follow(_ controller: FolderWindowController, id: String, to folder: URL, after saved: Task<Void, Never>?) {
        guard let state = controller.state else { return }
        let key = Task {
            await saved?.value
            return await FolderKey.resolveAsync(folder)
        }
        controller.onStateChange = nil
        replace(controller, with: folder, state: state, key: key, history: controller.history)
    }

    /// Shows another folder in a window.
    @discardableResult
    private func replace(_ old: FolderWindowController, with folder: URL, state: FolderViewState, key: Task<FolderKey?, Never>, history: FolderHistory) -> FolderWindowController? {
        guard let window = old.leaveWindow() else { return nil }
        let id = old.folder.standardizedFileURL.path
        springs.remove(id)
        windows[id] = nil
        let new = make(folder, state: state, key: key, takingOver: window)
        new.history = history
        // The Quick Look panel does not notice by itself.
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible { panel.updateController() }
        return new
    }

    // MARK: Opening

    /// The front folder window, if folders are to open in it.
    private var reusableWindow: FolderWindowController? {
        guard preferences.reusesWindow else { return nil }
        return NSApp.orderedWindows.lazy.filter(\.isVisible).compactMap { $0.windowController as? FolderWindowController }
            .first { [windows] in !$0.isPopUp && windows[$0.folder.standardizedFileURL.path] === $0 }
    }

    /// Where something chosen in a window should open, if not in a new one.
    private func host(for controller: FolderWindowController?) -> FolderWindowController? {
        guard preferences.reusesWindow else { return nil }
        // A pop-up window keeps its folder.
        return controller?.isPopUp == true ? reusableWindow : controller
    }

    private func open(_ items: [FileItem], in controller: FolderWindowController?) {
        guard !items.isEmpty, Self.agrees(toOpen: items.count, "items") else { return }
        // Several folders cannot share a window.
        let reused = items.count == 1 ? host(for: controller) : nil
        for item in items {
            // Looking first could wait for a lost server, with nothing to see meanwhile.
            if item.isVolume { openFolder(item.url, in: reused, from: iconFrame(of: item.url)) } else { open(item.url, in: reused, from: iconFrame(of: item.url)) }
        }
        // Last, because icons in a closed one are nowhere.
        controller?.closeToTab()
    }

    /// Asks first if that is a lot.
    private static func agrees(toOpen count: Int, _ what: String) -> Bool {
        if count <= 10 { return true }
        let alert = NSAlert()
        alert.messageText = "Open \(count) \(what)?"
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func explain(_ name: String, _ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(name)” can’t be opened."
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    private func open(_ items: [FileItem], with app: URL?) {
        guard let app = app ?? Self.chooseApp() else { return }
        Task {
            var files: [URL] = []
            for item in items {
                do {
                    switch try await ItemOpener.resolve(item.url) { case .folder(let url), .launch(let url): files.append(url) }
                } catch { Self.explain(item.name, error) }
            }
            guard !files.isEmpty else { return }
            do { _ = try await NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) } catch {
                Self.explain(files.count == 1 ? files[0].nameWithoutDisk : "\(files.count) items", error)
            }
        }
    }

    private static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message = "Choose an application to open this with."
        panel.prompt = "Open"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Apple's own Get Info windows, which Finder offers to other apps.
    func showInfo(_ urls: [URL]) {
        guard Self.agrees(toOpen: urls.count, "Info windows") else { return }
        if !askForInfo(urls) { commands.tell("Get Info could not be opened.", "Apple’s Finder shows it, and did not respond.") }
    }

    /// Replaced in tests, which should not open Finder's windows.
    var askForInfo: ([URL]) -> Bool = { urls in
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        return board.writeObjects(urls as [NSURL]) && NSPerformService("Finder/Show Info", board)
    }

    private func open(_ url: URL, in controller: FolderWindowController? = nil, from icon: CGRect? = nil) {
        Task {
            do {
                switch try await ItemOpener.resolve(url) {
                case .folder(let folder): openFolder(folder, in: controller, from: icon)
                case .launch(let file): _ = try await NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration())
                }
            } catch {
                Self.explain(url.nameWithoutDisk, error)
            }
        }
    }

    /// Where an item's icon is showing in its parent folder's window, if it is.
    private func iconFrame(of url: URL) -> CGRect? {
        FolderPath.enclosing(url).flatMap { windows[$0.path]?.iconFrame(for: url) }
    }

    /// Folders whose windows have yet to come back, by path.
    private var returning: [String] = []
    private var isQuitting = false
    /// What macOS asked to open before the old windows were back, which would cover it.
    private var handed: [URL] = []
    private var hasRestored = false

    /// Brings back the windows that were there when Finderp quit, with tabs
    /// closed. Opens a new window if that leaves no ordinary one.
    func restoreWindows() {
        let isFirst = windows.isEmpty && opening.isEmpty, ids = preferences.openFolders
        returning = ids
        // All at once, but shown in order, from the back.
        let found = ids.map { id in
            (id, Task { [store] () -> (key: FolderKey, state: FolderViewState?)? in
                guard let key = await FolderKey.resolveAsync(URL(fileURLWithPath: id, isDirectory: true)) else { return nil }
                return (key, await store.state(for: key))
            })
        }
        Task {
            var front: FolderWindowController?
            for (id, saved) in found {
                // A server may take its time, and holds up only its own window.
                if await first(within: .seconds(1), { _ = await saved.value; return true }) == true {
                    if let back = bringBack(id, await saved.value), !back.isPopUp { front = back }
                } else { Task { bringBack(id, await saved.value) } }
            }
            hasRestored = true
            defer {
                receive(handed)
                handed = []
            }
            // Something may have been opened meanwhile.
            guard isFirst, opening.isEmpty else { return }
            if let front { front.window?.makeKeyAndOrderFront(nil) } else if handed.isEmpty, windows.values.allSatisfy(\.isPopUp) { openFolder(preferences.newWindowFolder) }
        }
    }

    /// `saved` is nil if the folder is no longer there.
    @discardableResult
    private func bringBack(_ id: String, _ saved: (key: FolderKey, state: FolderViewState?)?) -> FolderWindowController? {
        returning.removeAll { $0 == id }
        defer { listWindows() }
        guard let saved, windows[id] == nil, !opening.contains(id) else { return nil }
        var state = saved.state ?? FolderViewState(frame: nextFrame())
        state.frame = reachable(state.frame)
        state.popUp?.isOpen = false
        let controller = make(URL(fileURLWithPath: id, isDirectory: true), state: state, key: Task { saved.key })
        if !controller.isPopUp { lastOrigin = CGPoint(x: state.frame.minX, y: state.frame.maxY) }
        controller.window?.orderFront(nil)
        return controller
    }

    private func reachable(_ frame: CGRect) -> CGRect {
        WindowGeometry.reachable(frame, titleHeight: look.skin.metrics.titleBarHeight, screens: NSScreen.screens.map(\.visibleFrame))
    }

    /// Notes which folders have windows, for the next start. The front one is last.
    private func listWindows() {
        // Until the last windows are back, the list still holds them.
        guard !isQuitting, accessRequest == nil else { return }
        let order = Dictionary(NSApp.orderedWindows.enumerated().map { (ObjectIdentifier($1), $0) }, uniquingKeysWith: min)
        func depth(_ controller: FolderWindowController) -> Int { controller.window.flatMap { order[ObjectIdentifier($0)] } ?? -1 }
        let shown = windows.map { (id: $0, depth: depth($1)) }.sorted { ($0.depth, $0.id) > ($1.depth, $1.id) }.map(\.id)
        preferences.openFolders = returning.filter { windows[$0] == nil } + shown
    }

    enum Step { case visit, back, forward }

    /// `controller` is one whose window should show the folder, unless another
    /// window has it already. `icon` is where a new window should appear to come from.
    func openFolder(_ folder: URL, in controller: FolderWindowController? = nil, _ step: Step = .visit, from icon: CGRect? = nil, select items: [URL] = [], isSpring: Bool = false, leaving parent: FolderWindowController? = nil) {
        let id = folder.standardizedFileURL.path
        if let existing = windows[id] {
            // This is the latest choice, so an earlier one must not follow it.
            if let window = controller?.window { turning[ObjectIdentifier(window)] = nil }
            if !items.isEmpty {
                (existing.window as? ClassicWindow)?.setShaded(false)
                existing.select(items)
            }
            if existing.isPopUp { (existing.window as? ClassicWindow)?.setShaded(false) }
            existing.window?.deminiaturize(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        if !items.isEmpty { toSelect[id] = items }
        let window = controller?.window
        if let window { turning[ObjectIdentifier(window)] = id }
        guard opening.insert(id).inserted else { return }
        Task {
            let key = Task { await FolderKey.resolveAsync(folder) }
            // A slow server must not hold the window back.
            let known = await first(within: .milliseconds(500)) { await key.value }
            var state: FolderViewState?
            if let known { state = await store.state(for: known) }
            opening.remove(id)
            // A folder with a pop-up window opens as one, wherever it was chosen.
            if let window, state?.popUp != nil { turning[ObjectIdentifier(window)] = nil }
            if let window, state?.popUp == nil {
                // Another folder may have been chosen meanwhile, or the window closed.
                guard turning[ObjectIdentifier(window)] == id else { toSelect[id] = nil; return }
                turning[ObjectIdentifier(window)] = nil
                if let current = window.windowController as? FolderWindowController, windows[current.folder.standardizedFileURL.path] === current {
                    turn(current, to: folder, step, id: id, state: state, key: key)
                } else { toSelect[id] = nil }
                return
            }
            // The drag may have gone elsewhere or ended meanwhile.
            if isSpring, !springs.open.contains(id) { return }
            show(folder, id: id, state: state, key: key, icon: icon ?? iconFrame(of: folder), isSpring: isSpring)
            if let parent { leave(parent) }
        }
    }

    /// Shows another folder in a window that stays where it is.
    private func turn(_ controller: FolderWindowController, to folder: URL, _ step: Step, id: String, state saved: FolderViewState?, key: Task<FolderKey?, Never>) {
        (controller.window as? ClassicWindow)?.setShaded(false)
        guard let window = controller.window, var state = saved ?? controller.state else { return }
        if saved == nil {
            state.frame = window.frame
            state.expandedFolders = nil
            state.iconPlaces = nil
        }
        var history = controller.history
        // The way back may have changed since it was chosen.
        switch step {
        case .back where history.back?.standardizedFileURL.path == id: history.goBack()
        case .forward where history.forward?.standardizedFileURL.path == id: history.goForward()
        default: history.visit(folder)
        }
        // Carries on from the folder just left, if it is in this one.
        let items = toSelect.removeValue(forKey: id) ?? [controller.folder]
        let new = replace(controller, with: folder, state: state, key: key, history: history)
        new?.select(items)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Opens a folder during a drag, until the drag goes elsewhere or ends.
    /// If the folder is the window's own, the drag is over its tab.
    private func spring(_ folder: URL, from controller: FolderWindowController?) {
        let id = folder.standardizedFileURL.path, parent = controller?.isPopUp == true && controller !== windows[id] ? controller : nil
        if let existing = windows[id] {
            if existing.isPopUp, let window = existing.window as? ClassicWindow, window.isShaded {
                if existing === controller { springs.restart(with: id) } else { springs.add(id) }
                window.setShaded(false)
            }
            existing.window?.orderFrontRegardless()
            if let parent { leave(parent) }
        } else if !opening.contains(id) {
            springs.add(id)
            // The pop-up window stays until the new one is on its way, to keep the drag from what is behind.
            openFolder(folder, isSpring: true, leaving: parent)
        }
    }

    /// Closes a pop-up window that a drag went through.
    private func leave(_ controller: FolderWindowController) {
        springs.remove(controller.folder.standardizedFileURL.path)
        controller.closeToTab()
    }

    private func show(_ folder: URL, id: String, state: FolderViewState?, key: Task<FolderKey?, Never>, icon: CGRect?, isSpring: Bool) {
        var state = state ?? FolderViewState(frame: nextFrame())
        state.frame = reachable(state.frame)
        let items = toSelect.removeValue(forKey: id) ?? []
        if !items.isEmpty || isSpring { state.isShaded = false }
        state.popUp?.isOpen = true
        let controller = make(folder, state: state, key: key)
        controller.select(items)
        if !controller.isPopUp { lastOrigin = CGPoint(x: state.frame.minX, y: state.frame.maxY) }
        ZoomRects.run(icon: icon, window: controller.window?.frame ?? state.frame) { [weak self, weak controller] in
            guard isSpring else { controller?.window?.makeKeyAndOrderFront(nil); return }
            // The drag may be from another app, which stays the active one.
            if self?.windows[id] === controller { controller?.window?.orderFrontRegardless() }
        }
    }

    /// Makes a window without showing it.
    @discardableResult
    private func make(_ folder: URL, state: FolderViewState, key: Task<FolderKey?, Never>, takingOver window: ClassicWindow? = nil) -> FolderWindowController {
        let id = folder.standardizedFileURL.path
        let controller = FolderWindowController(folder: folder, state: state, look: look, preferences: preferences, commands: commands, loader: loader, takingOver: window)
        controller.connect(with: connector)
        controller.onOpen = { [weak self, weak controller] in self?.open($0, in: controller) }
        controller.onOpenWith = { [weak self] in self?.open($0, with: $1) }
        controller.onInfo = { [weak self] in self?.showInfo($0) }
        controller.onOpenFolder = { [weak self, weak controller] in self?.openFolder($0, in: self?.host(for: controller)) }
        // These stay in the window even if the setting has been turned off since.
        controller.onGoBack = { [weak self, weak controller] in if let controller, let back = controller.history.back { self?.openFolder(back, in: controller, .back) } }
        controller.onGoForward = { [weak self, weak controller] in if let controller, let next = controller.history.forward { self?.openFolder(next, in: controller, .forward) } }
        controller.onSpring = { [weak self, weak controller] in self?.spring($0, from: controller) }
        controller.onDragEnter = { [weak self] in self?.springs.entered(id) }
        controller.onReceive = { [weak self, weak controller] in
            guard let self, let controller else { return }
            // A pop-up window that opened for the drag has done its work.
            if !controller.isPopUp { springs.dropped(on: id) } else if springs.open.contains(id) { leave(controller) }
        }
        controller.onClose = { [weak self, weak controller] in
            guard let self else { return }
            springs.remove(id)
            windows[id] = nil
            listWindows()
            if let frame = controller?.window?.frame, let icon = iconFrame(of: folder) { ZoomRects.run(icon: icon, window: frame, closing: true) {} }
        }
        controller.onStateChange = { [weak self, store] new in
            self?.listWindows()
            Task { if let key = await key.value { await store.set(new, for: key) } }
        }
        windows[id] = controller
        listWindows()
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
