import CoreServices
import Foundation

/// Looks for items by name in a folder and everything inside it.
///
/// Spotlight answers at once but leaves things out, and does not say what, so
/// the folders are always read too. That also covers servers and disks that are
/// not indexed. Both follow the same rules: not inside packages or hidden
/// folders, not through links, and not on other disks mounted inside.
public struct FileSearcher: Sendable {
    public enum News: Sendable {
        /// An item can be found twice.
        case found([FileItem])
        /// A folder could not be read.
        case skippedFolder
    }

    var read: DirectoryLoader.Reader = { try FileItem(url: $0) }
    /// The system's list of disks, which never waits for a server.
    var mounts: @Sendable () -> [MountedDisks.Mount] = MountedDisks.mounts
    /// Paths of matching items in some folders, up to a limit.
    var spotlight: @Sendable (NameQuery, [String], Int) -> [String] = FileSearcher.askSpotlight
    /// Called before each folder is read. Tests use it to hold up the reading.
    var willRead: @Sendable (String) -> Void = { _ in }

    public init() {}

    /// Ends when every folder has been read. Fails if the first one cannot be.
    /// Each search has threads of its own, as a lost server can hold one for minutes.
    public func search(for query: NameQuery, in folder: URL, showHidden: Bool = false, limit: Int = 10_000) -> AsyncThrowingStream<News, any Error> {
        AsyncThrowingStream { continuation in
            let cancelled = CancelFlag()
            continuation.onTermination = { _ in cancelled.set() }
            let disks = mounts(), places = places(for: folder, in: disks)
            Self.detach {
                let walk = Walk(searcher: self, query: query, showHidden: showHidden, disks: disks, cancelled: cancelled) { continuation.yield($0) }
                do {
                    try walk.run(places, isOptional: FolderPath.isComputer(folder))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            guard !places.contains(where: { MountedDisks.server(holding: $0, in: disks) != nil }) else { return }
            Self.detach {
                let paths = spotlight(query, places + places.flatMap(DirectoryLoader.counterparts), limit)
                Walk(searcher: self, query: query, showHidden: showHidden, disks: disks, cancelled: cancelled) { continuation.yield($0) }.check(paths, in: places)
            }
        }
    }

    /// The computer is every local disk. Servers have to be asked for.
    func places(for folder: URL) -> [String] { places(for: folder, in: mounts()) }
    private func places(for folder: URL, in disks: [MountedDisks.Mount]) -> [String] {
        guard FolderPath.isComputer(folder) else { return [folder.standardizedFileURL.path] }
        return disks.filter { $0.isLocal && $0.isShown }.map(\.path)
    }

    private static func detach(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.name = "finderp.file-searcher"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private static func askSpotlight(_ query: NameQuery, in folders: [String], limit: Int) -> [String] {
        guard let search = MDQueryCreate(kCFAllocatorDefault, query.spotlight as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(search, folders as CFArray, 0)
        MDQuerySetMaxCount(search, limit)
        guard MDQueryExecute(search, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(search)).compactMap { index in
            guard let result = MDQueryGetResultAtIndex(search, index) else { return nil }
            return MDItemCopyAttribute(Unmanaged<MDItem>.fromOpaque(result).takeUnretainedValue(), kMDItemPath) as? String
        }
    }
}

/// One thread's part of a search.
private final class Walk {
    let searcher: FileSearcher
    let query: NameQuery
    let showHidden: Bool
    let cancelled: CancelFlag
    let tell: (FileSearcher.News) -> Void
    private let disks: Set<String>
    private var batch: [FileItem] = []
    private var lastSent = ContinuousClock.now
    private var known: [String: Bool] = [:]

    init(searcher: FileSearcher, query: NameQuery, showHidden: Bool, disks: [MountedDisks.Mount], cancelled: CancelFlag, tell: @escaping (FileSearcher.News) -> Void) {
        self.searcher = searcher
        self.query = query
        self.showHidden = showHidden
        self.cancelled = cancelled
        self.tell = tell
        self.disks = Set(disks.map { FolderSizer.everyday($0.path) })
        // Looking must not download what is only in iCloud. The thread is ours.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    // MARK: Reading folders

    /// Folders nearest the top come first. `isOptional` is for several places,
    /// where one that cannot be read should not end the search.
    func run(_ places: [String], isOptional: Bool) throws {
        for top in places {
            // The system's list of disks has real paths.
            guard let resolved = realpath(top, nil) else {
                if isOptional { tell(.skippedFolder); continue }
                throw SystemError(code: errno)
            }
            let real = FolderSizer.everyday(String(cString: resolved))
            free(resolved)
            var folders = [top], next = 0
            while next < folders.count {
                if cancelled.isSet { return }
                let path = folders[next]
                next += 1
                searcher.willRead(path)
                guard let directory = opendir(path) else {
                    let code = errno
                    if path == top, !isOptional { throw SystemError(code: code) }
                    if code != ENOENT { tell(.skippedFolder) }
                    continue
                }
                defer { closedir(directory) }
                folders += DirectoryLoader.counterparts(of: path)
                while let entry = readdir(directory) {
                    if cancelled.isSet { return }
                    let name = withUnsafePointer(to: &entry.pointee.d_name) {
                        $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
                    }
                    if name == "." || name == ".." || !showHidden && name.hasPrefix(".") { continue }
                    let type = Int32(entry.pointee.d_type), place = Self.join(path, name)
                    if type == DT_DIR || type == DT_UNKNOWN {
                        // Not even asked about, since a lost server would not answer.
                        if isDisk(place, top: top, real: real) { continue }
                        if mayEnter(place) { folders.append(place) }
                    }
                    if query.matches(name) { add(place, isFolder: type == DT_DIR) }
                    if !batch.isEmpty, ContinuousClock.now - lastSent > .milliseconds(100) { send() }
                }
                // The next folder may never answer.
                if !batch.isEmpty { send() }
            }
        }
        send()
    }

    private static func join(_ folder: String, _ name: String) -> String { folder == "/" ? "/" + name : folder + "/" + name }

    private func isDisk(_ path: String, top: String, real: String) -> Bool {
        disks.contains(path) || top != real && path.hasPrefix(top) && disks.contains(real + path.dropFirst(top.count))
    }

    /// Whether this is a folder to look in.
    private func mayEnter(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
        if !showHidden, info.st_flags & UInt32(UF_HIDDEN) != 0 { return false }
        // Asking is slow, and packages have an extension.
        guard (path as NSString).lastPathComponent.contains(".") else { return true }
        return (try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]).isPackage) != true
    }

    private func add(_ path: String, isFolder: Bool? = nil) {
        let url = isFolder.map { URL(fileURLWithPath: path, isDirectory: $0) } ?? URL(fileURLWithPath: path)
        // One that has just gone is left out.
        if let item = try? searcher.read(url), showHidden || !item.isHidden { batch.append(item) }
    }

    private func send() {
        if !batch.isEmpty { tell(.found(batch)) }
        batch = []
        lastSent = .now
    }

    // MARK: Checking Spotlight's answers

    func check(_ paths: [String], in places: [String]) {
        let tops = places + places.flatMap(DirectoryLoader.counterparts)
        for path in paths.lazy.map(FolderSizer.everyday) {
            if cancelled.isSet { return }
            guard query.matches((path as NSString).lastPathComponent), isReachable(path, from: tops) else { continue }
            add(path)
            if ContinuousClock.now - lastSent > .milliseconds(100) { send() }
        }
        send()
    }

    /// Whether reading the folders would lead here too.
    private func isReachable(_ path: String, from tops: [String]) -> Bool {
        guard let top = tops.filter({ path.hasPrefix($0 == "/" ? "/" : $0 + "/") }).max(by: { $0.count < $1.count }) else { return false }
        var folder = (path as NSString).deletingLastPathComponent, passed: [String] = [], isOpen = true
        while folder.count > top.count {
            if let answer = known[folder] { isOpen = answer; break }
            passed.append(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        // From the top down, so that nothing past a lost server is asked about.
        for folder in passed.reversed() {
            if isOpen {
                let name = (folder as NSString).lastPathComponent
                isOpen = !disks.contains(folder) && !disks.contains("/private" + folder) && (showHidden || !name.hasPrefix(".")) && mayEnter(folder)
            }
            known[folder] = isOpen
        }
        return isOpen && !disks.contains(path)
    }
}
