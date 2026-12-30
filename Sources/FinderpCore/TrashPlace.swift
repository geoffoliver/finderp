import Foundation

/// Where deleted items are kept. Each disk has its own Trash, and the Trash
/// window shows them as one.
public struct TrashPlace: Sendable {
    /// The startup disk's, which stands for them all.
    public let folder: URL
    /// The other disks'. Some may not exist.
    let others: @Sendable () -> [URL]

    /// Servers are left out, because one that has stopped answering would hold up the window.
    public static let system = TrashPlace(folder: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appending(path: ".Trash", directoryHint: .isDirectory)) {
        MountedDisks.localDisks().map { URL(fileURLWithPath: "\($0)/.Trashes/\(getuid())", isDirectory: true) }
    }

    init(folder: URL, others: @escaping @Sendable () -> [URL]) {
        self.folder = folder
        self.others = others
    }

    public func isTrash(_ url: URL) -> Bool { url.standardizedFileURL.path == folder.standardizedFileURL.path }

    /// Whether this is the Trash or anything in it, on any disk, judged by path alone.
    public func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path, top = folder.standardizedFileURL.path
        return path == top || path.hasPrefix(top + "/") || path.contains("/.Trashes/")
    }

    /// Everything in the Trash, hidden items included, or nil if it cannot be read.
    public func count() async -> Int? {
        // Finder's own notes are not something anyone deleted.
        try? await DirectoryLoader(showHidden: true, trash: self).loadAll(folder).count { $0.url.lastPathComponent != ".DS_Store" }
    }
}
