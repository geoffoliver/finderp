import Foundation

/// Works out how much folders hold, two at a time, each on a thread of its own.
///
/// Sizes are kept while their folders are wanted. One whose contents change is
/// measured again, but a folder that never stops changing has to wait.
@MainActor
final class FolderSizer {
    private struct Entry {
        let path: String
        var size: Int64?
        var running: CancelFlag?
        var isMeasured = false
        /// Something inside changed since the last measurement began.
        var isStale = false
        /// When it may be measured again.
        var due = ContinuousClock.now
    }

    /// Called when sizes have arrived, a few times a second at most.
    var onSizes: (() -> Void)?
    private let loader: DirectoryLoader
    private var wanted: [URL] = []
    private var entries: [URL: Entry] = [:]
    private var places: [String: URL] = [:]
    /// Folders not measured yet, the next one last.
    private var fresh: [URL] = []
    private var stale: Set<URL> = []
    private var running = 0
    private static let atOnce = 2
    private var alarm: Task<Void, Never>?
    private var newsIsDue = false

    init(loader: DirectoryLoader) { self.loader = loader }

    func size(of url: URL) -> Int64? { entries[url]?.size }

    /// Measures these, in this order, and forgets all others.
    func want(_ urls: [URL]) {
        guard urls != wanted else { return }
        wanted = urls
        let kept = Set(urls)
        for (url, entry) in entries where !kept.contains(url) {
            if let flag = entry.running {
                flag.set()
                running -= 1
            }
            entries[url] = nil
            places[entry.path] = nil
            stale.remove(url)
        }
        let waiting = Set(fresh)
        fresh = []
        for url in urls {
            if entries[url] == nil {
                let entry = Entry(path: url.standardizedFileURL.path)
                entries[url] = entry
                places[entry.path] = url
                fresh.append(url)
            } else if waiting.contains(url) { fresh.append(url) }
        }
        fresh.reverse()
        next()
    }

    /// `changed` holds paths from `folder`, or is nil for everything in it.
    func contentsChanged(_ changed: Set<String>?, in folder: URL) {
        guard !entries.isEmpty else { return }
        let top = folder.standardizedFileURL.path, start = top == "/" ? "/" : top + "/"
        if let changed {
            for path in changed where !path.isEmpty {
                // Every folder above the change holds it too.
                var place = start + path
                while place.count > top.count {
                    if let url = places[place] { mark(url) }
                    place = (place as NSString).deletingLastPathComponent
                }
            }
        } else {
            for (url, entry) in entries where entry.path.hasPrefix(start) { mark(url) }
        }
        next()
    }

    private func mark(_ url: URL) {
        // One still waiting for its first turn will see the change.
        guard let entry = entries[url], entry.running != nil || entry.isMeasured else { return }
        entries[url]?.isStale = true
        if entry.running == nil { stale.insert(url) }
    }

    private func next() {
        while running < Self.atOnce, let url = fresh.popLast() { start(url) }
        alarm?.cancel()
        alarm = nil
        while running < Self.atOnce {
            guard let (url, due) = stale.compactMap({ url in entries[url].map { (url, $0.due) } }).min(by: { $0.1 < $1.1 }) else { return }
            guard due <= .now else {
                alarm = Task { [weak self] in
                    try? await Task.sleep(until: due, clock: .continuous)
                    if !Task.isCancelled { self?.next() }
                }
                return
            }
            stale.remove(url)
            start(url)
        }
    }

    private func start(_ url: URL) {
        let flag = CancelFlag(), began = ContinuousClock.now
        entries[url]?.running = flag
        entries[url]?.isStale = false
        running += 1
        let thread = Thread { [weak self, loader] in
            let size = loader.measure(url, loader.mounts(), flag)
            Task { @MainActor in self?.finished(url, size, flag, took: .now - began) }
        }
        thread.name = "finderp.folder-sizer"
        thread.qualityOfService = .utility
        thread.start()
    }

    private func finished(_ url: URL, _ size: Int64?, _ flag: CancelFlag, took: Duration) {
        guard var entry = entries[url], entry.running === flag else { return }
        running -= 1
        let isNews = entry.size != size
        entry.running = nil
        entry.isMeasured = true
        entry.size = size
        // Large folders take longer, so they wait longer.
        entry.due = .now + max(loader.measurePause, took * 20)
        if entry.isStale { stale.insert(url) }
        entries[url] = entry
        if isNews { tell() }
        next()
    }

    private func tell() {
        guard !newsIsDue else { return }
        newsIsDue = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.newsIsDue = false
            self?.onSizes?()
        }
    }

    // MARK: Measuring

    /// Adds up the files in a folder, hidden ones and packages included. Leaves
    /// out other disks and whatever may not be read. Returns nil if the folder
    /// itself cannot be read, is on a server, or `cancelled` is set.
    nonisolated static func measure(_ folder: URL, mounts: [MountedDisks.Mount], cancelled: CancelFlag) -> Int64? {
        guard MountedDisks.server(holding: folder.standardizedFileURL.path, in: mounts) == nil else { return nil }
        // Looking must not download what is only in iCloud. The thread is ours.
        let policy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy) }

        guard let real = realpath(folder.path, nil) else { return nil }
        let top = everyday(String(cString: real))
        free(real)
        guard MountedDisks.server(holding: top, in: mounts) == nil else { return nil }
        let disks = Set(mounts.map { everyday($0.path) })
        var total: Int64 = 0, folders = [top], seen: Set<FileID> = []
        while let path = folders.popLast() {
            if cancelled.isSet { return nil }
            guard let directory = opendir(path) else {
                if path == top { return nil }
                continue
            }
            defer { closedir(directory) }
            while let entry = readdir(directory) {
                if cancelled.isSet { return nil }
                let type = Int32(entry.pointee.d_type)
                withUnsafePointer(to: &entry.pointee.d_name) { field in
                    field.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { name in
                        if strcmp(name, ".") == 0 || strcmp(name, "..") == 0 { return }
                        func inside() -> String { (path == "/" ? "/" : path + "/") + String(cString: name) }
                        if type == DT_DIR || type == DT_UNKNOWN {
                            let place = inside()
                            // Not even asked about, since a lost server would not answer.
                            if disks.contains(place) { return }
                            if type == DT_DIR { return folders.append(place) }
                        }
                        var info = stat()
                        guard fstatat(dirfd(directory), name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return }
                        if info.st_mode & S_IFMT == S_IFDIR { return folders.append(inside()) }
                        if info.st_nlink > 1, !seen.insert(FileID(disk: info.st_dev, number: info.st_ino)).inserted { return }
                        total += Int64(info.st_size)
                    }
                }
            }
        }
        return total
    }

    private struct FileID: Hashable { let disk: dev_t, number: ino_t }

    /// The startup disk is two volumes that appear as one.
    private nonisolated static func everyday(_ path: String) -> String {
        let data = "/System/Volumes/Data"
        return path.hasPrefix(data + "/") ? String(path.dropFirst(data.count)) : path
    }
}
