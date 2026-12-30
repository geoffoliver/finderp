import AppKit
import FinderpCore

extension Notification.Name {
    /// Sent after Finderp changes files. The `userInfo` holds a `FileCommands.Change`.
    static let filesDidChange = Notification.Name("FinderpFilesDidChange")
}

/// Runs file operations for every window. Asks, explains, and remembers how to undo.
@MainActor
final class FileCommands {
    struct Change: Sendable {
        /// Paths of folders that need reading again.
        let folders: Set<String>
        let relocations: [UndoRecord.Relocation]

        init(folders: Set<String>, relocations: [UndoRecord.Relocation]) {
            self.folders = folders
            self.relocations = relocations
        }
        init?(_ notification: Notification) {
            guard let change = notification.userInfo?["change"] as? Change else { return nil }
            self = change
        }
    }

    static let shared = FileCommands(queue: FileOperationQueue())

    /// Replaced in tests, where nobody can answer.
    var tell: @MainActor (_ message: String, _ info: String) -> Void = FileCommands.showAlert
    var confirm: @MainActor (_ message: String, _ info: String, _ button: String) -> Bool = FileCommands.askAlert

    private let queue: FileOperationQueue
    private var undoable: [UndoRecord] = []
    private var redoable: [UndoRecord] = []
    private var running = 0
    private var finishing: [CheckedContinuation<Void, Never>] = []

    init(queue: FileOperationQueue) { self.queue = queue }

    var isRunning: Bool { running > 0 }

    /// Waits until nothing is running, so that quitting cannot interrupt a change.
    func finish() async {
        if isRunning { await withCheckedContinuation { finishing.append($0) } }
    }

    @discardableResult
    func run(_ operation: FileOperation) async -> FileOperationResult {
        var result = await perform(operation)
        if let record = result.undo {
            undoable.append(record)
            redoable = []
        }
        explain(result, operation)
        if !result.withoutTrash.isEmpty, confirmDeleting(result.withoutTrash) {
            let deletion = FileOperation.deletePermanently(result.withoutTrash)
            let deleted = await perform(deletion)
            explain(deleted, deletion)
            result.withoutTrash = []
        }
        return result
    }

    // MARK: Undo

    var undoTitle: String? { undoable.last.map { "Undo " + $0.action.title } }
    var redoTitle: String? { redoable.last.map { "Redo " + $0.action.title } }
    // What was done last is not known until everything has finished.
    var canUndo: Bool { !isRunning && !undoable.isEmpty }
    var canRedo: Bool { !isRunning && !redoable.isEmpty }

    /// Nil if there is nothing to undo now.
    @discardableResult
    func undo() async -> FileOperationResult? {
        guard canUndo, let record = undoable.popLast() else { return nil }
        let result = await perform(.undo(record))
        if let reverse = result.undo { redoable.append(reverse) }
        explain(result, .undo(record))
        return result
    }

    @discardableResult
    func redo() async -> FileOperationResult? {
        guard canRedo, let record = redoable.popLast() else { return nil }
        let result = await perform(.undo(record))
        if let reverse = result.undo { undoable.append(reverse) }
        explain(result, .undo(record))
        return result
    }

    // MARK: Running

    private func perform(_ operation: FileOperation) async -> FileOperationResult {
        running += 1
        let result = await queue.run(operation)
        running -= 1
        let change = Change(folders: result.foldersToRead, relocations: result.relocations)
        NotificationCenter.default.post(name: .filesDidChange, object: self, userInfo: ["change": change])
        if !isRunning {
            finishing.forEach { $0.resume() }
            finishing = []
        }
        return result
    }

    private func explain(_ result: FileOperationResult, _ operation: FileOperation) {
        let reasons = result.failures.compactMap(\.error.errorDescription)
        guard let first = reasons.first else { return }
        if reasons.count == 1 { return tell(first, "") }
        let shown = 6
        var info = reasons.prefix(shown).joined(separator: "\n")
        if reasons.count > shown { info += "\nAnd \(reasons.count - shown) more." }
        tell("\(reasons.count) items could not be \(operation.pastTense).", info)
    }

    private func confirmDeleting(_ urls: [URL]) -> Bool {
        let what = urls.count == 1 ? "“\(urls[0].nameWithoutDisk)”" : "\(urls.count) items"
        return confirm("\(what) will be deleted immediately.", "This disk has no Trash. You can’t undo this.", "Delete")
    }

    private static func showAlert(_ message: String, _ info: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = info
        alert.runModal()
    }

    /// Return does nothing here, so that it cannot delete by accident.
    private static func askAlert(_ message: String, _ info: String, _ button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = message
        alert.informativeText = info
        let agree = alert.addButton(withTitle: button)
        agree.keyEquivalent = ""
        agree.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1B}"
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private extension UndoRecord.Action {
    var title: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move"
        case .duplicate: "Duplicate"
        case .makeAlias: "Make Alias"
        case .rename: "Rename"
        case .newFolder: "New Folder"
        case .trash: "Move to Trash"
        }
    }
}

private extension FileOperation {
    var pastTense: String {
        switch self {
        case .copy: "copied"
        case .move: "moved"
        case .duplicate: "duplicated"
        case .makeAlias: "given an alias"
        case .rename: "renamed"
        case .newFolder: "made"
        case .trash: "moved to the Trash"
        case .deletePermanently: "deleted"
        case .undo: "put back"
        }
    }
}
