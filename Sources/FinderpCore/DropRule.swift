import Foundation

/// Which disk a path is on, from the system's own list, so it never waits for a server.
public struct MountedDisks: Sendable {
    private let points: Set<String>

    init(points: [String]) {
        // Foundation leaves "/private" out of paths, and the system's list does not.
        self.points = Set(points).union(points.lazy.filter { $0.hasPrefix("/private/") }.map { String($0.dropFirst("/private".count)) })
    }

    public static func current() -> MountedDisks {
        let list = mounts()
        return MountedDisks(points: list.isEmpty ? ["/"] : list.map(\.path))
    }

    /// Disks other than the startup disk that are not servers, and that macOS shows.
    static func localDisks() -> [String] {
        mounts().filter { $0.isLocal && $0.isShown && $0.path.hasPrefix("/Volumes/") }.map(\.path)
    }

    struct Mount: Equatable {
        let path: String
        /// A device such as "/dev/disk7s1", or a server's address.
        let source: String
        let isLocal: Bool
        /// False for disks macOS keeps to itself.
        let isShown: Bool
        var capacity: Int64?

        /// What to connect to again, for a server macOS can be asked for by address.
        var address: URL? {
            if isLocal { return nil }
            return source.hasPrefix("//") ? URL(string: "smb:" + source) : source.contains("://") ? URL(string: source) : nil
        }

        /// Whether `path` is this disk or on it. Foundation leaves "/private" out
        /// of paths, and the system's list does not.
        func holds(_ path: String) -> Bool {
            [path, "/private" + path].contains { $0 == self.path || $0.hasPrefix(self.path == "/" ? "/" : self.path + "/") }
        }
    }

    /// The server a path is on, or nil if it is on a local disk.
    static func server(holding path: String, in mounts: [Mount]) -> Mount? {
        mounts.filter { $0.path != "/" && $0.holds(path) }.max { $0.path.count < $1.path.count }.flatMap { $0.isLocal ? nil : $0 }
    }

    static func mounts() -> [Mount] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        // Room for a few that appear meanwhile.
        let room = Int(count) + 4
        let list = Array(unsafeUninitializedCapacity: room) { (buffer: inout UnsafeMutableBufferPointer<statfs>, filled: inout Int) in
            filled = Int(max(0, getfsstat(buffer.baseAddress, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT)))
        }
        return list.map { entry in
            func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
            return Mount(path: text(entry.f_mntonname), source: text(entry.f_mntfromname),
                         isLocal: entry.f_flags & UInt32(MNT_LOCAL) != 0, isShown: entry.f_flags & UInt32(MNT_DONTBROWSE) == 0,
                         capacity: Int64(clamping: entry.f_blocks.multipliedReportingOverflow(by: UInt64(entry.f_bsize)).partialValue))
        }
    }

    /// Where the disk is mounted. The startup disk's two halves count as one.
    public func disk(holding path: String) -> String {
        var path = path
        while path != "/", !path.isEmpty {
            if points.contains(path) { return path == "/System/Volumes/Data" ? "/" : path }
            path = (path as NSString).deletingLastPathComponent
        }
        return "/"
    }
}

/// What dropping items on a folder should do, judged by path alone.
public enum DropRule {
    public enum Action: Sendable { case copy, move }

    /// Moves within a disk and copies between disks, if both are allowed.
    /// Holding Option or Command allows only one. Nil if the drop makes no sense.
    public static func action(for sources: [URL], into folder: URL, canCopy: Bool, canMove: Bool, disks: MountedDisks) -> Action? {
        guard !sources.isEmpty, canCopy || canMove, !FolderPath.isComputer(folder) else { return nil }
        let target = folder.standardizedFileURL.path, paths = sources.map(\.standardizedFileURL.path)
        if paths.contains(where: { $0 == "/" || $0 == target || target.hasPrefix($0 + "/") }) { return nil }
        if canMove, paths.allSatisfy({ ($0 as NSString).deletingLastPathComponent == target }) { return nil }
        guard canCopy, canMove else { return canCopy ? .copy : .move }
        let disk = disks.disk(holding: target)
        return paths.allSatisfy { disks.disk(holding: $0) == disk } ? .move : .copy
    }
}
