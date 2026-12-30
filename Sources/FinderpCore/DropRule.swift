import Foundation

/// Which disk a path is on, from the system's own list, so it never waits for a server.
public struct MountedDisks: Sendable {
    private let points: Set<String>

    init(points: [String]) { self.points = Set(points) }

    public static func current() -> MountedDisks {
        let list = list()
        return MountedDisks(points: list.isEmpty ? ["/"] : list.map(\.path))
    }

    /// Disks other than the startup disk that are not servers, and that macOS shows.
    static func localDisks() -> [String] {
        list().filter { $0.flags & UInt32(MNT_LOCAL) != 0 && $0.flags & UInt32(MNT_DONTBROWSE) == 0 && $0.path.hasPrefix("/Volumes/") }.map(\.path)
    }

    private static func list() -> [(path: String, flags: UInt32)] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        // Room for a few that appear meanwhile.
        let room = Int(count) + 4
        let list = Array(unsafeUninitializedCapacity: room) { (buffer: inout UnsafeMutableBufferPointer<statfs>, filled: inout Int) in
            filled = Int(max(0, getfsstat(buffer.baseAddress, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT)))
        }
        return list.map { entry in
            (withUnsafeBytes(of: entry.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, entry.f_flags)
        }
    }

    /// Where the disk is mounted. The startup disk's two halves count as one.
    func disk(holding path: String) -> String {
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
