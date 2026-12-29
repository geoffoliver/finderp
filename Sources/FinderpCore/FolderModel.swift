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
    public var sortOrder: FolderSort {
        didSet { if sortOrder != oldValue { items = sortOrder.sorted(items); onChange?() } }
    }

    private let loader: DirectoryLoader
    private var task: Task<Void, Never>?
    private var needsAnotherLoad = false
    private var watcher: FolderWatcher?
    private var isLocal = true

    public init(url: URL, sortOrder: FolderSort = FolderSort(), loader: DirectoryLoader = DirectoryLoader()) {
        self.url = url
        self.sortOrder = sortOrder
        self.loader = loader
    }

    /// Loads the folder and keeps it up to date until `stop`.
    public func start() {
        guard watcher == nil else { return }
        let watcher = FolderWatcher(folder: url) { [weak self] in Task { @MainActor in self?.reload() } }
        self.watcher = watcher
        watcher.start { [weak self] isLocal in
            Task { @MainActor in
                self?.isLocal = isLocal
                // Catches anything that changed before watching began.
                if isLocal { self?.reload() }
            }
        }
        reload()
    }

    public func stop() {
        watcher?.stop()
        watcher = nil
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
                self?.finish([], phase: Self.failure(error, folder: url))
            }
        }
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
        if needsAnotherLoad { needsAnotherLoad = false; reload() }
    }

    private func checkSpace() {
        Task { [weak self, url] in
            guard let bytes = await DirectoryLoader.availableBytes(at: url), let self, bytes != availableBytes else { return }
            availableBytes = bytes
            onChange?()
        }
    }

    private static func failure(_ error: any Error, folder: URL) -> Phase {
        let e = error as NSError
        let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        if e.domain == NSCocoaErrorDomain && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(e.code) || posix == Int(ENOENT) {
            let name = folder.lastPathComponent.replacingOccurrences(of: ":", with: "/")
            return .failed(message: "The folder “\(name)” can’t be found. It may have been moved, renamed or deleted.", isPermission: false)
        }
        let denied = e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoPermissionError
            || posix == Int(EPERM) || posix == Int(EACCES)
        return .failed(message: e.localizedDescription, isPermission: denied)
    }
}
