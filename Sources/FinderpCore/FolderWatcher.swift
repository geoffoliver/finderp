import CoreServices
import Foundation

/// Calls `onChange` when something directly inside a folder changes.
///
/// Local folders use FSEvents. Servers may not report changes made by other
/// computers, so those are checked on a slow timer instead.
final class FolderWatcher: @unchecked Sendable {
    // All mutable state is only touched on `queue`.
    private let queue = DispatchQueue(label: "finderp.folder-watcher", qos: .utility)
    private let folder: URL
    private let pollInterval: TimeInterval
    private let onChange: @Sendable () -> Void
    private var stream: FSEventStreamRef?
    private var timer: (any DispatchSourceTimer)?
    private var stopped = false
    private var watchedPath = ""

    init(folder: URL, pollInterval: TimeInterval = 30, onChange: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.pollInterval = pollInterval
        self.onChange = onChange
    }

    /// `ready` says whether the folder is on a local disk.
    func start(ready: @escaping @Sendable (_ isLocal: Bool) -> Void) {
        queue.async { [self] in
            // Both of these may wait for a server, which is why they are here.
            let isLocal = (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) ?? true
            let path = Self.realPath(folder.path)
            guard !stopped else { return }
            watchedPath = path
            if isLocal { startStream() } else { startTimer() }
            ready(isLocal)
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            timer?.cancel()
            timer = nil
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
        }
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .seconds(2))
        timer.setEventHandler { [onChange] in onChange() }
        timer.resume()
        self.timer = timer
    }

    private func startStream() {
        // The stream keeps the watcher alive until stop() releases it.
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                if let info { _ = Unmanaged<FolderWatcher>.fromOpaque(info).retain() }
                return info
            },
            release: { info in if let info { Unmanaged<FolderWatcher>.fromOpaque(info).release() } },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: CFArray.self) as? [String] ?? []
            watcher.handle((0..<count).map { (list.indices.contains($0) ? list[$0] : "", flags[$0]) })
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [watchedPath] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3, FSEventStreamCreateFlags(flags))
        else { return startTimer() }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func handle(_ events: [(path: String, flags: FSEventStreamEventFlags)]) {
        let always = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
        // Changes deeper inside, such as those in ~/Library, are not ours.
        let relevant = events.contains { event in
            event.flags & always != 0 || Self.trimmed(event.path) == Self.trimmed(watchedPath)
        }
        if relevant && !stopped { onChange() }
    }

    private static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
