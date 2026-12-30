import FinderpCore
import Foundation

/// One operation while it runs.
@MainActor
final class FileJob {
    let operation: FileOperation
    var progress: FileOperationProgress?
    /// True once it has run long enough to be worth showing.
    var isShown = false
    var cancel: () -> Void = {}
    private(set) var isStopping = false

    init(_ operation: FileOperation) { self.operation = operation }

    /// What is already finished stays done, and can be undone.
    func stop() {
        isStopping = true
        cancel()
    }

    var title: String { operation.presentTense }

    /// Nil until it is known how much there is to do.
    var fraction: Double? {
        guard let progress else { return nil }
        if progress.totalBytes > 0 { return min(1, Double(progress.completedBytes) / Double(progress.totalBytes)) }
        return progress.totalItems > 0 ? Double(progress.completedItems) / Double(progress.totalItems) : nil
    }

    var detail: String {
        if isStopping { return "Stopping…" }
        guard let progress else { return "Preparing…" }
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let amount = progress.totalBytes > 0 ? "\(size(progress.completedBytes)) of \(size(progress.totalBytes))"
            : "\(min(progress.completedItems + 1, progress.totalItems)) of \(progress.totalItems)"
        return "\(progress.itemName.replacingOccurrences(of: ":", with: "/")) — \(amount)"
    }
}

extension FileOperation {
    /// Whether stopping it partway is worth asking about.
    var canTakeLong: Bool {
        switch self {
        case .copy, .move, .duplicate, .deletePermanently, .undo: true
        case .makeAlias, .rename, .newFolder, .trash, .label: false
        }
    }

    private var items: [URL] {
        switch self {
        case .copy(let urls, _), .move(let urls, _), .duplicate(let urls), .makeAlias(let urls), .trash(let urls), .deletePermanently(let urls), .label(let urls, _): urls
        case .rename(let url, _), .newFolder(let url): [url]
        case .undo: []
        }
    }
    var itemCount: Int { items.count }

    /// Whether this reads or changes anything on a disk. Undoing might.
    func uses(_ disk: URL, _ disks: MountedDisks) -> Bool {
        if case .undo = self { return true }
        var places = items
        if case .copy(_, let folder) = self { places.append(folder) }
        if case .move(_, let folder) = self { places.append(folder) }
        let disk = disk.standardizedFileURL.path
        return places.contains { disks.disk(holding: $0.standardizedFileURL.path) == disk }
    }

    var presentTense: String {
        let what = items.count == 1 ? "“\(items[0].nameWithoutDisk)”" : "\(items.count) items"
        return switch self {
        case .copy(_, let folder): "Copying \(what) to “\(folder.displayName)”"
        case .move(_, let folder): "Moving \(what) to “\(folder.displayName)”"
        case .duplicate: "Duplicating \(what)"
        case .makeAlias: "Making an alias of \(what)"
        case .rename: "Renaming \(what)"
        case .newFolder: "Making a folder in \(what)"
        case .trash: "Moving \(what) to the Trash"
        case .deletePermanently: "Deleting \(what)"
        case .label: "Labelling \(what)"
        case .undo(let record): "Undoing \(record.action.title)"
        }
    }
}
