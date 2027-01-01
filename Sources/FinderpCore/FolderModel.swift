import Foundation

/// The contents of one open folder.
@MainActor
public final class FolderModel {
    public enum Phase: Equatable, Sendable {
        case loading, loaded
        case failed(message: String, isPermission: Bool)
        /// The server is not answering, or is gone. `items` are what was last known.
        case disconnected(message: String, isTrying: Bool)
    }

    public let url: URL
    public private(set) var items: [FileItem] = []
    public private(set) var phase: Phase = .loading
    /// Free space on the folder's disk, once known.
    public private(set) var space: DiskSpace?
    /// True while the disk is being read, including quiet refreshes.
    public var isBusy: Bool { task != nil }
    public var onChange: (() -> Void)?
    /// Paths of changed folders inside this one, or nil if any may have changed.
    var onChangeBelow: ((Set<String>?) -> Void)?
    /// The same, but only for changes that were seen to happen.
    var onStir: ((Set<String>?) -> Void)?
    /// How much a folder here holds, if that is known.
    var folderSize: (URL) -> Int64? = { _ in nil }
    /// Called when there is nothing left to read.
    var onIdle: (() -> Void)?
    private(set) var isStarted = false
    var isRemote: Bool { !isLocal }
    /// The server this was on when it was opened. It may be gone since.
    let server: MountedDisks.Mount?
    /// Where the server is mounted, or nil for a local disk.
    public var serverPath: String? { server?.path }
    /// Connects to a server again, and returns where. Only `retry` uses it.
    public var reconnect: (@Sendable (URL) async throws -> [URL])?
    var isDisconnected: Bool { if case .disconnected = phase { true } else { false } }
    public var sortOrder: FolderSort {
        didSet { if sortOrder != oldValue { items = sortOrder.sorted(items); onChange?() } }
    }

    /// A change applies from the next reading.
    var loader: DirectoryLoader
    private var task: Task<Void, Never>?
    private var needsAnotherLoad = false
    private var watcher: FolderWatcher?
    private var isLocal: Bool
    private var watchdog: Task<Void, Never>?
    private var lastNews = ContinuousClock.now
    /// Whether `items` are the whole folder, as it once was.
    private var hasLoaded = false
    /// Whether something here was renamed or moved since `items` were read.
    private(set) var isOutdated = false

    public init(url: URL, sortOrder: FolderSort = FolderSort(), loader: DirectoryLoader = DirectoryLoader()) {
        self.url = url
        self.sortOrder = sortOrder
        self.loader = loader
        server = MountedDisks.server(holding: url.standardizedFileURL.path, in: loader.mounts())
        isLocal = server == nil
    }

    /// Loads the folder and keeps it up to date until `stop`. Leave out
    /// `watching` if a folder above is already watching this one.
    public func start(watching: Bool = true) {
        guard !isStarted else { return }
        isStarted = true
        defer { reload() }
        guard watching else { return }
        let watcher = FolderWatcher(folder: url, isServer: server != nil) { [weak self] changed in
            Task { @MainActor in
                self?.onStir?(changed)
                self?.diskChanged(changed)
            }
        }
        self.watcher = watcher
        watcher.start { [weak self] isLocal in
            Task { @MainActor in
                self?.isLocal = isLocal
                // Catches anything that changed before watching began.
                if isLocal { self?.diskChanged(nil) }
            }
        }
    }

    private func diskChanged(_ changed: Set<String>?) {
        guard isStarted else { return }
        if changed?.contains("") ?? true { reload() }
        onChangeBelow?(changed)
    }

    public func stop() {
        watcher?.stop()
        watcher = nil
        isStarted = false
        endReading()
    }

    private func endReading() {
        task?.cancel()
        task = nil
        watchdog?.cancel()
        watchdog = nil
        needsAnotherLoad = false
    }

    /// Call when the window becomes active. Servers may not report changes.
    public func refreshIfRemote() {
        if !isLocal { reload() }
    }

    public func reload() {
        // One read at a time. A slow server would otherwise collect a queue.
        guard task == nil else {
            needsAnotherLoad = true
            // A stuck reading may never end, and must not keep others waiting.
            if isDisconnected { onIdle?() }
            return
        }
        if case .failed = phase { phase = .loading; onChange?() }
        read()
    }

    /// Reads again because someone asked. Gives up on a reading that is stuck,
    /// and connects again if the server is gone.
    public func retry() {
        guard case .disconnected(let message, false) = phase else { return reload() }
        endReading()
        phase = .disconnected(message: message, isTrying: true)
        onChange?()
        read(connecting: reconnect)
    }

    private func read(connecting reconnect: (@Sendable (URL) async throws -> [URL])? = nil) {
        task = Task { [weak self, loader, url, server] in
            if let server, !Self.isMounted(server, loader) {
                var message = "“\(Self.name(server.path))” is no longer connected."
                if let reconnect, let address = server.address {
                    do {
                        let places = try await reconnect(address).map(\.standardizedFileURL.path)
                        if let other = places.first, !places.contains(where: server.holds) {
                            message = "“\(Self.name(server.path))” is connected again as “\(Self.name(other))”. Open it from the computer’s window."
                        }
                    } catch is CancellationError {} catch { message = error.localizedDescription }
                }
                if Task.isCancelled { return }
                guard Self.isMounted(server, loader) else {
                    self?.finish(nil, phase: .disconnected(message: message, isTrying: false))
                    return
                }
            }
            self?.watch()
            var gathered: [FileItem] = []
            var lastShown = ContinuousClock.now
            do {
                for try await batch in loader.load(url) {
                    if Task.isCancelled { return }
                    gathered += batch
                    self?.heard()
                    // Only a first load shows partial results. A refresh waits.
                    if self?.phase == .loading, ContinuousClock.now - lastShown > .milliseconds(250) {
                        self?.show(gathered)
                        lastShown = .now
                    }
                }
                if Task.isCancelled { return }
                // Where a server was, macOS can leave an empty folder.
                if let server, !Self.isMounted(server, loader) { throw SystemError(code: ENOTCONN) }
                self?.finish(gathered, phase: .loaded)
            } catch {
                if Task.isCancelled { return }
                if let server, !Self.isMounted(server, loader) {
                    self?.finish(nil, phase: .disconnected(message: "“\(Self.name(server.path))” is no longer connected.", isTrying: false))
                } else if let server, LostConnection.caused(error) {
                    self?.finish(nil, phase: .disconnected(message: Self.silence(server), isTrying: false))
                } else { self?.finish([], phase: Self.failure(error, folder: url, isTrash: loader.trash.isTrash(url))) }
            }
        }
    }

    // MARK: Servers that stop answering

    private static func isMounted(_ server: MountedDisks.Mount, _ loader: DirectoryLoader) -> Bool { loader.mounts().contains { $0.path == server.path } }
    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "/") }
    private static func silence(_ server: MountedDisks.Mount) -> String { "“\(name(server.path))” is not answering. The server may be off, or the network may be down." }

    /// Says so if a server is silent for too long. The reading carries on, so
    /// the folder comes back by itself if the server does.
    private func watch() {
        guard let server else { return }
        lastNews = .now
        watchdog?.cancel()
        watchdog = Task { [weak self, patience = loader.patience] in
            while let since = self?.lastNews, ContinuousClock.now - since < patience {
                try? await Task.sleep(for: patience - (ContinuousClock.now - since))
                if Task.isCancelled { return }
            }
            guard let self, task != nil else { return }
            watchdog = nil
            phase = .disconnected(message: Self.silence(server), isTrying: false)
            onChange?()
            onIdle?()
        }
    }

    /// Something arrived.
    private func heard() {
        lastNews = .now
        guard isDisconnected, let server, Self.isMounted(server, loader) else { return }
        phase = hasLoaded ? .loaded : .loading
        onChange?()
        watch()
    }

    /// Call after renaming or moving something here. Starts again if a reading
    /// is under way, since it may be older than the change.
    func restartReading() {
        isOutdated = true
        guard task != nil else { return }
        endReading()
        reload()
    }

    /// Call when `folderSize` has something new to say.
    func sizesChanged() {
        let new = sized(items)
        guard new != items else { return }
        items = sortOrder.key == .size ? sortOrder.sorted(new) : new
        onChange?()
    }

    private func sized(_ items: [FileItem]) -> [FileItem] {
        items.map { item in
            guard item.needsMeasuring else { return item }
            var item = item
            item.folderSize = folderSize(item.url)
            return item
        }
    }

    private func show(_ new: [FileItem]) {
        let sorted = sortOrder.sorted(sized(new))
        guard sorted != items else { return }
        items = sorted
        onChange?()
    }

    /// Nil keeps the items there are.
    private func finish(_ new: [FileItem]?, phase newPhase: Phase) {
        let sorted = new.map { sortOrder.sorted(sized($0)) } ?? items
        if new != nil { hasLoaded = newPhase == .loaded }
        if newPhase == .loaded { isOutdated = false }
        watchdog?.cancel()
        watchdog = nil
        let changed = sorted != items || newPhase != phase
        items = sorted
        phase = newPhase
        task = nil
        if changed { onChange?() }
        if newPhase == .loaded { checkSpace() }
        if needsAnotherLoad { needsAnotherLoad = false; reload() } else { onIdle?() }
    }

    private func checkSpace() {
        // Each disk has its own.
        guard !FolderPath.isComputer(url) else { return }
        Task { [weak self, url] in
            guard let new = await DirectoryLoader.space(at: url), let self, new != space else { return }
            space = new
            onChange?()
        }
    }

    static func failure(_ error: any Error, folder: URL, isTrash: Bool) -> Phase {
        let e = error as NSError
        let name = isTrash ? "Trash" : "folder “\(folder.lastPathComponent.replacingOccurrences(of: ":", with: "/"))”"
        let posix = LostConnection.posixCode(error)
        if e.domain == NSCocoaErrorDomain && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(e.code) || posix == ENOENT {
            return .failed(message: "The \(name) can’t be found. It may have been moved, renamed or deleted.", isPermission: false)
        }
        let denied = e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoPermissionError
            || posix == EPERM || posix == EACCES
        return .failed(message: denied ? "You don’t have permission to open the \(name)." : e.localizedDescription, isPermission: denied)
    }
}
