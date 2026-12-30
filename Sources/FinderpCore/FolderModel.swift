import Foundation

/// The contents of one open folder.
@MainActor
public final class FolderModel {
    public enum Phase: Equatable, Sendable {
        case loading, loaded
        case failed(message: String, isPermission: Bool)
    }

    public let url: URL
    public private(set) var items: [FileItem] = []
    public private(set) var phase: Phase = .loading
    /// Free space on the folder's disk, once known.
    public private(set) var availableBytes: Int64?
    /// True while the disk is being read, including quiet refreshes.
    public var isBusy: Bool { task != nil }
    public var onChange: (() -> Void)?
    /// Paths of changed folders inside this one, or nil if any may have changed.
    var onChangeBelow: ((Set<String>?) -> Void)?
    /// Called when there is nothing left to read.
    var onIdle: (() -> Void)?
    private(set) var isStarted = false
    var isRemote: Bool { !isLocal }
    public var sortOrder: FolderSort {
        didSet { if sortOrder != oldValue { items = sortOrder.sorted(items); onChange?() } }
    }

    /// A change applies from the next reading.
    var loader: DirectoryLoader
    private var task: Task<Void, Never>?
    private var needsAnotherLoad = false
    private var watcher: FolderWatcher?
    private var isLocal = true

    public init(url: URL, sortOrder: FolderSort = FolderSort(), loader: DirectoryLoader = DirectoryLoader()) {
        self.url = url
        self.sortOrder = sortOrder
        self.loader = loader
    }

    /// Loads the folder and keeps it up to date until `stop`. Leave out
    /// `watching` if a folder above is already watching this one.
    public func start(watching: Bool = true) {
        guard !isStarted else { return }
        isStarted = true
        defer { reload() }
        guard watching else { return }
        let watcher = FolderWatcher(folder: url) { [weak self] changed in Task { @MainActor in self?.diskChanged(changed) } }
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
        task?.cancel()
        task = nil
        needsAnotherLoad = false
    }

    /// Call when the window becomes active. Servers may not report changes.
    public func refreshIfRemote() {
        if !isLocal { reload() }
    }

    public func reload() {
        // One read at a time. A slow server would otherwise collect a queue.
        guard task == nil else { needsAnotherLoad = true; return }
        if case .failed = phase { phase = .loading; onChange?() }
        task = Task { [weak self, loader, url] in
            var gathered: [FileItem] = []
            var lastShown = ContinuousClock.now
            do {
                for try await batch in loader.load(url) {
                    gathered += batch
                    // Only a first load shows partial results. A refresh waits.
                    if self?.phase == .loading, ContinuousClock.now - lastShown > .milliseconds(250) {
                        self?.show(gathered)
                        lastShown = .now
                    }
                }
                if Task.isCancelled { return }
                self?.finish(gathered, phase: .loaded)
            } catch {
                if Task.isCancelled { return }
                self?.finish([], phase: Self.failure(error, folder: url, isTrash: loader.trash.isTrash(url)))
            }
        }
    }

    /// Starts again if a reading is under way, since it may be older than a change just made.
    func restartReading() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        needsAnotherLoad = false
        reload()
    }

    private func show(_ new: [FileItem]) {
        let sorted = sortOrder.sorted(new)
        guard sorted != items else { return }
        items = sorted
        onChange?()
    }

    private func finish(_ new: [FileItem], phase newPhase: Phase) {
        let sorted = sortOrder.sorted(new)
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
            guard let bytes = await DirectoryLoader.availableBytes(at: url), let self, bytes != availableBytes else { return }
            availableBytes = bytes
            onChange?()
        }
    }

    private static func failure(_ error: any Error, folder: URL, isTrash: Bool) -> Phase {
        let e = error as NSError
        let name = isTrash ? "Trash" : "folder “\(folder.lastPathComponent.replacingOccurrences(of: ":", with: "/"))”"
        let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        if e.domain == NSCocoaErrorDomain && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(e.code) || posix == Int(ENOENT) {
            return .failed(message: "The \(name) can’t be found. It may have been moved, renamed or deleted.", isPermission: false)
        }
        let denied = e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoPermissionError
            || posix == Int(EPERM) || posix == Int(EACCES)
        return .failed(message: denied ? "You don’t have permission to open the \(name)." : e.localizedDescription, isPermission: denied)
    }
}
