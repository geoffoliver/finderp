import AppKit
import FinderpCore
import FinderpSkin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let look = SkinAppearance.shared
    private let store = WindowStateStore(file: WindowStateStore.defaultFile)
    private var windows: [String: FolderWindowController] = [:]
    private var opening: Set<String> = []
    private var lastOrigin: CGPoint?
    private lazy var settings = SettingsWindowController(look: look, preferences: .shared)

    func applicationWillFinishLaunching(_ notification: Notification) { NSApp.mainMenu = MainMenu.build() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if windows.isEmpty && opening.isEmpty { openFolder(Preferences.shared.newWindowFolder) }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && windows.isEmpty { openFolder(Preferences.shared.newWindowFolder) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { open($0) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await store.flush()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Commands

    @objc func newWindow(_ sender: Any?) { openFolder(Preferences.shared.newWindowFolder) }
    @objc func goToPlace(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { openFolder(url) } }
    @objc func showSettings(_ sender: Any?) { settings.window?.makeKeyAndOrderFront(nil) }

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
        windows[url.deletingLastPathComponent().standardizedFileURL.path]?.iconFrame(for: url)
    }

    /// `icon` is where the window should appear to come from.
    private func openFolder(_ folder: URL, from icon: CGRect? = nil) {
        let id = folder.standardizedFileURL.path
        if let existing = windows[id] {
            existing.window?.deminiaturize(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard opening.insert(id).inserted else { return }
        Task {
            let key = Task { await FolderKey.resolveAsync(folder) }
            // A slow server must not hold the window back.
            let known = await first(within: .milliseconds(500)) { await key.value }
            var state: FolderViewState?
            if let known { state = await store.state(for: known) }
            opening.remove(id)
            show(folder, id: id, state: state, key: key, icon: icon ?? iconFrame(of: folder))
        }
    }

    private func show(_ folder: URL, id: String, state: FolderViewState?, key: Task<FolderKey?, Never>, icon: CGRect?) {
        var state = state ?? FolderViewState(frame: nextFrame())
        state.frame = WindowGeometry.reachable(state.frame, titleHeight: look.skin.metrics.titleBarHeight, screens: NSScreen.screens.map(\.visibleFrame))
        let controller = FolderWindowController(folder: folder, state: state, look: look, preferences: .shared)
        controller.onOpen = { [weak self] in self?.open($0) }
        controller.onOpenFolder = { [weak self] in self?.openFolder($0) }
        controller.onClose = { [weak self, weak controller] in
            guard let self else { return }
            windows[id] = nil
            if let frame = controller?.window?.frame, let icon = iconFrame(of: folder) { ZoomRects.run(icon: icon, window: frame, closing: true) {} }
        }
        controller.onStateChange = { [store] new in
            Task { if let key = await key.value { await store.set(new, for: key) } }
        }
        windows[id] = controller
        lastOrigin = CGPoint(x: state.frame.minX, y: state.frame.maxY)
        ZoomRects.run(icon: icon, window: state.frame) { [weak controller] in controller?.window?.makeKeyAndOrderFront(nil) }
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
