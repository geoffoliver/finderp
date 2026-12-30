import Foundation
import Synchronization

/// Reads a folder off the main thread, in batches, until finished or cancelled.
///
/// Reads run on their own queue rather than Swift's shared thread pool, so a
/// server that has stopped answering cannot hold up unrelated work.
public struct DirectoryLoader: Sendable {
    public typealias Reader = @Sendable (URL) throws -> FileItem

    private static let queue = DispatchQueue(label: "finderp.directory-loader", qos: .userInitiated, attributes: .concurrent)

    var showHidden: Bool
    let batchSize: Int
    let read: Reader
    let trash: TrashPlace

    public init(showHidden: Bool = false, batchSize: Int = 256, trash: TrashPlace = .system, read: @escaping Reader = { try FileItem(url: $0) }) {
        self.showHidden = showHidden
        self.batchSize = max(1, batchSize)
        self.trash = trash
        self.read = read
    }

    public func load(_ folder: URL) -> AsyncThrowingStream<[FileItem], any Error> {
        AsyncThrowingStream { continuation in
            let cancelled = CancelFlag()
            continuation.onTermination = { _ in cancelled.set() }
            Self.queue.async {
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

    /// Free space on the disk holding `folder`.
    public static func availableBytes(at folder: URL) async -> Int64? {
        await withCheckedContinuation { done in
            queue.async {
                // A fresh URL avoids an earlier answer. Servers only give the second value.
                let v = try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
                let important = v?.volumeAvailableCapacityForImportantUsage ?? 0
                done.resume(returning: important > 0 ? important : v?.volumeAvailableCapacity.map(Int64.init))
            }
        }
    }

    private func enumerate(_ folder: URL, cancelled: CancelFlag, yield: ([FileItem]) -> Void) throws {
        var batch: [FileItem] = []
        var seen: Set<String> = []
        let isComputer = FolderPath.isComputer(folder), isTrash = trash.isTrash(folder)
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
                guard !seen.contains(url.lastPathComponent), let item = try isComputer ? readDisk(url) : readItem(url) else { continue }
                if item.isHidden {
                    // The hidden link to Safari would take the place of the real one.
                    let isStandIn = item.isAlias && source == folder && extras.contains { FileManager.default.fileExists(atPath: $0.appending(path: url.lastPathComponent).path) }
                    if !showHidden || isStandIn { continue }
                }
                seen.insert(url.lastPathComponent)
                batch.append(item)
                if batch.count == batchSize { yield(batch); batch = [] }
            }
            if let error = failure.error, !isOptional { throw error }
        }
        if !batch.isEmpty { yield(batch) }
    }

    /// The startup disk is listed among the others as a link to "/". Leaves out
    /// disks macOS keeps to itself, and folders left where a disk used to be.
    private func readDisk(_ url: URL) throws -> FileItem? {
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        let disk = link == "/" ? URL(fileURLWithPath: "/", isDirectory: true) : url
        let values = try? disk.resourceValues(forKeys: [.isVolumeKey, .volumeIsBrowsableKey])
        guard values?.isVolume == true, values?.volumeIsBrowsable != false else { return nil }
        return try readItem(disk)
    }

    /// Returns nil for an item deleted while the folder was being read. An item
    /// that exists but cannot be described is still listed, by name.
    private func readItem(_ url: URL) throws -> FileItem? {
        do { return try read(url) } catch {
            var info = stat()
            if lstat(url.path, &info) != 0, errno == ENOENT { return nil }
            return FileItem(url: url, name: url.lastPathComponent, kind: .document, kindDescription: "Unknown",
                            isHidden: url.lastPathComponent.hasPrefix("."))
        }
    }

    /// Apple's own applications live on sealed system volumes. Finder shows them
    /// as part of /Applications, so do the same. Safari has a volume of its own,
    /// and only a hidden link in /Applications.
    private static func systemCounterparts(of folder: URL) -> [URL] {
        let paths = switch folder.standardizedFileURL.path {
        case "/Applications": ["/System/Applications", "/System/Cryptexes/App/System/Applications"]
        case "/Applications/Utilities": ["/System/Applications/Utilities"]
        default: [String]()
        }
        return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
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
