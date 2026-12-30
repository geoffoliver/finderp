import Foundation

/// Where deleted items go. Tests use a folder of their own.
struct TrashCan: Sendable {
    /// Returns where the item went, if known. Throws `CocoaError.featureUnsupported` if the disk has no Trash.
    let move: @Sendable (URL) throws -> URL?
    let exists: @Sendable (_ disk: URL) -> Bool

    static let system = TrashCan(
        move: { url in
            var new: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &new)
            return new as URL?
        },
        exists: { (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: $0, create: false)) != nil })
}

/// Every change Finderp makes to files goes through here, off the main thread.
///
/// Operations run side by side, so a rename never waits for a long copy.
public final class FileOperationQueue: Sendable {
    public typealias ProgressHandler = @Sendable (FileOperationProgress) -> Void
    public typealias ConflictHandler = @Sendable (FileConflict) async -> ConflictAnswer

    private static let queue = DispatchQueue(label: "finderp.file-operations", qos: .userInitiated, attributes: .concurrent)
    private let trash: TrashCan
    private let progressInterval: Duration

    public convenience init() { self.init(trash: .system) }

    init(trash: TrashCan, progressInterval: Duration = .milliseconds(100)) {
        self.trash = trash
        self.progressInterval = progressInterval
    }

    /// Cancel the surrounding task to stop. What is already finished stays done
    /// and can be undone. The handlers are not called on the main thread.
    public func run(
        _ operation: FileOperation, onProgress: @escaping ProgressHandler = { _ in },
        onConflict: @escaping ConflictHandler = { _ in ConflictAnswer(.stop) }
    ) async -> FileOperationResult {
        let cancelled = CancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                Self.queue.async { [trash, progressInterval] in
                    let runner = FileOperationRunner(trash: trash, cancelled: cancelled, progressInterval: progressInterval,
                                                     onProgress: onProgress, onConflict: onConflict)
                    done.resume(returning: runner.run(operation))
                }
            }
        } onCancel: { cancelled.set() }
    }
}
