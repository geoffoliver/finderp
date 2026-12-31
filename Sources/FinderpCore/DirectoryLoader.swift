import Foundation
import Synchronization

public struct DiskSpace: Equatable, Sendable {
    public var available: Int64
    public var used: Int64?

    public init(available: Int64, used: Int64?) {
        self.available = available
        self.used = used
    }
}

/// Reads a folder off the main thread, in batches, until finished or cancelled.
///
/// Each reading has a thread of its own. A server that has stopped answering
/// can keep one for minutes, and shared threads would run out.
public struct DirectoryLoader: Sendable {
    public typealias Reader = @Sendable (URL) throws -> FileItem

    private static func detach(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.name = "finderp.directory-loader"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    var showHidden: Bool
    let batchSize: Int
    let read: Reader
    let trash: TrashPlace
    /// How long a server may say nothing before its folders count as disconnected.
    var patience = Duration.seconds(10)
    /// How often a slow reading says that it is getting somewhere.
    var heartbeat = Duration.seconds(1)
    /// The system's list of disks, which never waits for a server.
    var mounts: @Sendable () -> [MountedDisks.Mount] = MountedDisks.mounts
    /// Adds up a folder, or returns nil if it cannot or is cancelled.
    var measure: @Sendable (URL, [MountedDisks.Mount], CancelFlag) -> Int64? = { FolderSizer.measure($0, mounts: $1, cancelled: $2) }
    /// The least time before a folder that keeps changing is measured again.
    var measurePause = Duration.seconds(10)

    public init(showHidden: Bool = false, batchSize: Int = 256, trash: TrashPlace = .system, read: @escaping Reader = { try FileItem(url: $0) }) {
        self.showHidden = showHidden
        self.batchSize = max(1, batchSize)
        self.trash = trash
        self.read = read
    }

    /// A batch can be empty, which only shows that the disk is still answering.
    public func load(_ folder: URL) -> AsyncThrowingStream<[FileItem], any Error> {
        AsyncThrowingStream { continuation in
            let cancelled = CancelFlag()
            continuation.onTermination = { _ in cancelled.set() }
            Self.detach {
                do {
                    try enumerate(folder, cancelled: cancelled) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    public func loadAll(_ folder: URL) async throws -> [FileItem] {
        var all: [FileItem] = []
        for try await batch in load(folder) { all += batch }
        return all
    }

    /// How full the disk holding `folder` is.
    public static func space(at folder: URL) async -> DiskSpace? {
        await withCheckedContinuation { done in
            detach {
                // A fresh URL avoids an earlier answer. Servers only give the second value.
                let v = try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
                let important = v?.volumeAvailableCapacityForImportantUsage ?? 0
                let available = important > 0 ? important : v?.volumeAvailableCapacity.map(Int64.init)
                done.resume(returning: available.map { free in
                    DiskSpace(available: free, used: v?.volumeTotalCapacity.map { max(0, Int64($0) - free) })
                })
            }
        }
    }

    private func enumerate(_ folder: URL, cancelled: CancelFlag, yield: ([FileItem]) -> Void) throws {
        var batch: [FileItem] = []
        var seen: Set<String> = []
        var lastYield = ContinuousClock.now
        func send() {
            yield(batch)
            batch = []
            lastYield = .now
        }
        if FolderPath.isComputer(folder) { return try listDisks(cancelled: cancelled, yield: yield) }
        let isRemote = MountedDisks.server(holding: folder.standardizedFileURL.path, in: mounts()) != nil, isTrash = trash.isTrash(folder)
        let extras = (isTrash ? trash.others() : Self.systemCounterparts(of: folder)).filter { FileManager.default.fileExists(atPath: $0.path) }
        for source in [folder] + extras {
            // Disks can have items of the same name in the Trash, and one that
            // cannot be read should not hide the others.
            if isTrash { seen = [] }
            let isOptional = isTrash && source != folder
            if isOptional, (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true { continue }
            guard try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: source, NSLocalizedDescriptionKey: "This item is not a folder."])
            }
            let failure = FirstError()
            guard let entries = FileManager.default.enumerator(
                at: source, includingPropertiesForKeys: FileItem.resourceKeys, options: [.skipsSubdirectoryDescendants],
                errorHandler: { _, error in failure.record(error); return true })
            else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: source]) }

            for case let url as URL in entries {
                if cancelled.isSet { return }
                if ContinuousClock.now - lastYield > heartbeat { send() }
                guard !seen.contains(url.lastPathComponent), let item = try readItem(url, isRemote: isRemote) else { continue }
                if item.isHidden {
                    // The hidden link to Safari would take the place of the real one.
                    let isStandIn = item.isAlias && source == folder && extras.contains { FileManager.default.fileExists(atPath: $0.appending(path: url.lastPathComponent).path) }
                    if !showHidden || isStandIn { continue }
                }
                seen.insert(url.lastPathComponent)
                batch.append(item)
                if batch.count == batchSize { send() }
            }
            if let error = failure.error, !isOptional { throw error }
        }
        if !batch.isEmpty { yield(batch) }
    }

    /// Servers are described from the system's list alone. Asking a lost one
    /// anything, even whether it is a disk, would hold up all the others.
    private func listDisks(cancelled: CancelFlag, yield: ([FileItem]) -> Void) throws {
        let computer = FolderPath.computer.path
        let servers = mounts().filter { !$0.isLocal && ($0.path as NSString).deletingLastPathComponent == computer }
        var items = servers.filter(\.isShown).map { server in
            let url = URL(fileURLWithPath: server.path, isDirectory: true)
            return FileItem(url: url, name: url.lastPathComponent.replacingOccurrences(of: ":", with: "/"), kind: .folder, kindDescription: "Volume",
                            isVolume: true, capacity: server.capacity, isServer: true)
        }
        // Reads only names. Listing by URL would look at each disk too.
        for name in try FileManager.default.contentsOfDirectory(atPath: computer) {
            if cancelled.isSet { return }
            let path = computer + "/" + name
            if servers.contains(where: { $0.path == path }) { continue }
            if let item = try readDisk(URL(fileURLWithPath: path, isDirectory: true)), showHidden || !item.isHidden { items.append(item) }
        }
        yield(items)
    }

    /// The startup disk is listed among the others as a link to "/". Leaves out
    /// disks macOS keeps to itself, and folders left where a disk used to be.
    private func readDisk(_ url: URL) throws -> FileItem? {
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        let disk = link == "/" ? URL(fileURLWithPath: "/", isDirectory: true) : url
        let values = try? disk.resourceValues(forKeys: [.isVolumeKey, .volumeIsBrowsableKey])
        guard values?.isVolume == true, values?.volumeIsBrowsable != false else { return nil }
        return try readItem(disk, isRemote: false)
    }

    /// Returns nil for an item deleted while the folder was being read. An item
    /// that exists but cannot be described is still listed, by name, unless
    /// that is because the server went away.
    private func readItem(_ url: URL, isRemote: Bool) throws -> FileItem? {
        do { return try read(url) } catch {
            if isRemote, LostConnection.caused(error) { throw error }
            var info = stat()
            if lstat(url.path, &info) != 0 {
                let code = errno
                if code == ENOENT { return nil }
                if isRemote, LostConnection.codes.contains(code) { throw SystemError(code: code) }
            }
            return FileItem(url: url, name: url.lastPathComponent, kind: .document, kindDescription: "Unknown",
                            isHidden: url.lastPathComponent.hasPrefix("."))
        }
    }

    /// Apple's own applications live on sealed system volumes. Finder shows them
    /// as part of /Applications, so do the same. Safari has a volume of its own,
    /// and only a hidden link in /Applications.
    private static func systemCounterparts(of folder: URL) -> [URL] {
        counterparts(of: folder.standardizedFileURL.path).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    static func counterparts(of path: String) -> [String] {
        switch path {
        case "/Applications": ["/System/Applications", "/System/Cryptexes/App/System/Applications"]
        case "/Applications/Utilities": ["/System/Applications/Utilities"]
        default: []
        }
    }
    /// The folder that shows what is in this one, which is nearly always itself.
    public static func shownFolder(for folder: URL) -> URL {
        let path = folder.standardizedFileURL.path
        let shown = ["/Applications", "/Applications/Utilities"].first { counterparts(of: $0).contains(path) }
        return shown.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? folder
    }
}

final class CancelFlag: Sendable {
    private let value = Atomic(false)
    var isSet: Bool { value.load(ordering: .relaxed) }
    func set() { value.store(true, ordering: .relaxed) }
}

/// Only used from the single thread that runs one enumeration.
private final class FirstError {
    private(set) var error: (any Error)?
    func record(_ new: any Error) { if error == nil { error = new } }
}
