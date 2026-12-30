import Darwin
import Foundation

struct Cancelled: Error {}

/// A system error, and the file it concerns if that is not the obvious one.
struct SystemError: Error {
    let code: Int32
    var path: String?
}

/// The few direct uses of the file system that file operations are built from.
/// None of them ever replaces an existing item.
enum FileTree {
    static func info(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw SystemError(code: errno, path: url.path) }
        return info
    }

    static func exists(_ url: URL) -> Bool { (try? info(url)) != nil }

    static func isSame(_ a: stat, _ b: stat) -> Bool { a.st_dev == b.st_dev && a.st_ino == b.st_ino }

    /// Whether `folder` is the directory described by `container`, or anywhere inside it.
    static func contains(_ container: stat, _ folder: URL) -> Bool {
        guard container.isDirectory, let real = realpath(folder.path, nil) else { return false }
        defer { free(real) }
        var path = String(cString: real)
        while true {
            var here = stat()
            if lstat(path, &here) == 0, isSame(here, container) { return true }
            if path == "/" { return false }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    /// Renames without replacing. Throws EEXIST if the name is taken.
    static func rename(_ from: URL, to: URL) throws {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        // Some servers and disk formats cannot do both in one step.
        guard code == ENOTSUP || code == EINVAL else { throw SystemError(code: code) }
        if exists(to) { throw SystemError(code: EEXIST) }
        guard Darwin.rename(from.path, to.path) == 0 else { throw SystemError(code: errno) }
    }

    // MARK: Looking

    struct Scan: Equatable {
        struct Entry: Equatable {
            let type: mode_t
            let size: Int64
            let seconds: Int
            let nanoseconds: Int
        }
        /// Keyed by path from the top item, which is "".
        var entries: [String: Entry] = [:]
        var bytes: Int64 = 0
        var containsDisk = false

        /// Whether `copy` has everything here. It may have more, because some
        /// disks keep tags and other details in extra files.
        func isComplete(in copy: Scan) -> Bool {
            entries.allSatisfy { path, entry in copy.entries[path].map { $0.type == entry.type && $0.size == entry.size } ?? false }
        }
    }

    static func scan(_ url: URL, cancelled: CancelFlag) throws -> Scan {
        let path = url.path
        guard let name = strdup(path) else { throw SystemError(code: ENOMEM) }
        defer { free(name) }
        var roots: [UnsafeMutablePointer<CChar>?] = [name, nil]
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { throw SystemError(code: errno) }
        defer { fts_close(walk) }
        var scan = Scan(), device: dev_t?
        while let entry = fts_read(walk) {
            if cancelled.isSet { throw Cancelled() }
            let kind = Int32(entry.pointee.fts_info)
            if kind == FTS_DP { continue }
            guard kind != FTS_NS, let info = entry.pointee.fts_statp?.pointee else {
                throw SystemError(code: entry.pointee.fts_errno, path: String(cString: entry.pointee.fts_path))
            }
            if device == nil { device = info.st_dev }
            if info.st_dev != device { scan.containsDisk = true }
            let size = info.isFile ? info.st_size : 0
            scan.bytes += size
            scan.entries[String(String(cString: entry.pointee.fts_path).dropFirst(path.count))] =
                Scan.Entry(type: info.st_mode & S_IFMT, size: size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
        }
        return scan
    }

    // MARK: Copying

    /// Copies an item and everything in it to a name that must be free.
    /// `onBytes` gets the running total. Leaves a partial copy if it throws.
    static func copy(_ source: URL, to destination: URL, cancelled: CancelFlag, onBytes: @escaping (Int64) -> Void) throws {
        final class Context {
            let cancelled: CancelFlag, onBytes: (Int64) -> Void
            var done: Int64 = 0
            var error: SystemError?
            init(_ cancelled: CancelFlag, _ onBytes: @escaping (Int64) -> Void) {
                self.cancelled = cancelled
                self.onBytes = onBytes
            }
        }
        let callback: copyfile_callback_t = { what, stage, state, source, _, raw in
            let context = Unmanaged<Context>.fromOpaque(raw!).takeUnretainedValue()
            if stage == COPYFILE_ERR {
                if context.error == nil { context.error = SystemError(code: errno, path: source.map { String(cString: $0) }) }
                return COPYFILE_QUIT
            }
            if context.cancelled.isSet { return COPYFILE_QUIT }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var copied: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                context.onBytes(context.done + copied)
            } else if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_FINISH, let source {
                var info = stat()
                if lstat(source, &info) == 0, info.isFile { context.done += info.st_size }
                context.onBytes(context.done)
            }
            return COPYFILE_CONTINUE
        }
        if cancelled.isSet { throw Cancelled() }
        let context = Context(cancelled, onBytes)
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque())
        let flags = COPYFILE_ACL | COPYFILE_STAT | COPYFILE_XATTR | COPYFILE_DATA | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC
            | COPYFILE_NOFOLLOW_DST | COPYFILE_EXCL | COPYFILE_CLONE
        let status = withExtendedLifetime(context) { copyfile(source.path, destination.path, state, copyfile_flags_t(flags)) }
        let code = errno
        // Stopping partway also reports an error for the file it was on.
        if cancelled.isSet { throw Cancelled() }
        if let error = context.error { throw error }
        if status != 0 { throw SystemError(code: code) }
    }

    // MARK: Protection

    /// Unlocks an item Finderp has just made, so that it can be renamed.
    /// Returns what `lock` needs. Access rules are dropped, as Finder does.
    static func unlock(_ url: URL) -> UInt32 {
        if let empty = acl_init(1) {
            acl_set_link_np(url.path, ACL_TYPE_EXTENDED, empty)
            acl_free(UnsafeMutableRawPointer(empty))
        }
        guard let flags = try? info(url).st_flags, flags & locks != 0 else { return 0 }
        lchflags(url.path, flags & ~locks)
        return flags
    }

    static func lock(_ url: URL, _ flags: UInt32) { if flags != 0 { lchflags(url.path, flags) } }

    static let locks = UInt32(UF_IMMUTABLE | UF_APPEND)

    /// Deletes something only Finderp knows about, even if parts are locked.
    static func discard(_ url: URL) {
        guard exists(url) else { return }
        if (try? FileManager.default.removeItem(at: url)) != nil { return }
        func open(_ item: URL) {
            _ = unlock(item)
            guard let info = try? info(item), info.isDirectory else { return }
            chmod(item.path, 0o700)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: item.path)) ?? [] {
                open(item.appending(path: name, directoryHint: .notDirectory))
            }
        }
        open(url)
        try? FileManager.default.removeItem(at: url)
    }
}

extension stat {
    var isDirectory: Bool { st_mode & S_IFMT == S_IFDIR }
    var isFile: Bool { st_mode & S_IFMT == S_IFREG }
    var isLocked: Bool { st_flags & FileTree.locks != 0 }
}
