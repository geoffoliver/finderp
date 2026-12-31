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
        /// Whatever was in the Trash is gone for good.
        let emptiedTrash: Bool

        init(folders: Set<String>, relocations: [UndoRecord.Relocation], emptiedTrash: Bool = false) {
            self.folders = folders
            self.relocations = relocations
            self.emptiedTrash = emptiedTrash
        }
        init?(_ notification: Notification) {
            guard let change = notification.userInfo?["change"] as? Change else { return nil }
            self = change
        }
    }

    static let shared = FileCommands(queue: FileOperationQueue(), emptier: .finder, ejector: .system)

    /// Replaced in tests, where nobody can answer.
    var tell: @MainActor (_ message: String, _ info: String) -> Void = FileCommands.showAlert
    var confirm: @MainActor (_ message: String, _ info: String, _ button: String) -> Bool = FileCommands.askAlert

    var ask: @MainActor (ConflictQuestion) async -> ConflictAnswer = { await ConflictWindowController($0).ask() }
    /// Where Copy and Paste keep files.
    var pasteboard = NSPasteboard.general
    /// How long an operation runs before its progress is shown.
    var progressDelay = Duration.seconds(1)
    /// Called when a job is first shown, makes progress, or ends.
    var onJobsChange: (() -> Void)?

    let trash: TrashPlace
    private let queue: FileOperationQueue
    private let emptier: TrashEmptier
    private let ejector: DiskEjector
    private var isEmptying = false
    /// Paths of disks being ejected.
    private var ejecting: Set<String> = []
    /// Paths of disks that went because someone ejected them here.
    private var ejected: Set<String> = []
    private var jobs: [FileJob] = []
    private var undoable: [UndoRecord] = []
    private var redoable: [UndoRecord] = []
    private var isUndoing = false
    private var finishing: [CheckedContinuation<Void, Never>] = []

    init(queue: FileOperationQueue, trash: TrashPlace = .system, emptier: TrashEmptier = .none, ejector: DiskEjector = .none) {
        self.queue = queue
        self.trash = trash
        self.emptier = emptier
        self.ejector = ejector
    }

    var isRunning: Bool { !jobs.isEmpty }
    var shownJobs: [FileJob] { jobs.filter(\.isShown) }

    /// Waits until nothing is running, so that quitting cannot interrupt a change.
    func finish() async {
        if isRunning { await withCheckedContinuation { finishing.append($0) } }
    }

    /// The same, but a lost server may never let go, so after a while this asks.
    /// Returns whether to quit.
    func finish(patience: Duration) async -> Bool {
        if await first(within: patience, { await self.finish(); return true }) == true { return true }
        guard isRunning else { return true }
        return confirm("Finderp is waiting for a disk or server that is not answering.", "If you quit now, an unfinished copy may be left there. Originals are not removed until their copies are complete.", "Quit Anyway")
    }

    /// Asks before stopping anything that could take long. If this returns
    /// true, wait for `finish` before quitting.
    func mayQuit() -> Bool {
        let long = jobs.filter(\.operation.canTakeLong)
        guard !long.isEmpty else { return true }
        guard confirm("Finderp is still working on files.", "If you quit now, it stops. Files already finished stay as they are, and the rest are left alone.", "Stop and Quit") else { return false }
        long.forEach { $0.stop() }
        return true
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
    // An operation too short to be shown could finish at any moment, and so be
    // what Undo means. A long one can be stopped instead, and does not count.
    private var isSettled: Bool { !isUndoing && !isEmptying && jobs.allSatisfy(\.isShown) }
    var canUndo: Bool { isSettled && !undoable.isEmpty }
    var canRedo: Bool { isSettled && !redoable.isEmpty }

    /// Nil if there is nothing to undo now.
    @discardableResult
    func undo() async -> FileOperationResult? {
        guard canUndo, let record = undoable.popLast() else { return nil }
        isUndoing = true
        let result = await perform(.undo(record))
        isUndoing = false
        if let reverse = result.undo { redoable.append(reverse) }
        explain(result, .undo(record))
        return result
    }

    @discardableResult
    func redo() async -> FileOperationResult? {
        guard canRedo, let record = redoable.popLast() else { return nil }
        isUndoing = true
        let result = await perform(.undo(record))
        isUndoing = false
        if let reverse = result.undo { undoable.append(reverse) }
        explain(result, .undo(record))
        return result
    }

    // MARK: The Trash

    /// Off during other operations, because replacing and undoing keep things in the Trash.
    var canEmptyTrash: Bool { !isRunning && !isEmptying }

    /// Asks, then has Finder empty the Trash of every disk.
    func emptyTrash() async {
        guard canEmptyTrash else { return NSSound.beep() }
        isEmptying = true
        defer { isEmptying = false }
        // Without permission, or if a disk is slow to wake, the number is left out.
        let count = await first(within: .seconds(2)) { [trash] in await trash.count() }
        if count == 0 { return tell("The Trash is already empty.", "") }
        let what = switch count {
        case nil: "Everything in the Trash"
        case 1: "The item in the Trash"
        case let count?: "The \(count.formatted()) items in the Trash"
        }
        guard confirm("\(what) will be deleted permanently.", "You can’t undo this.", "Empty Trash") else { return }
        // Something may have begun while the question was open.
        guard !isRunning else { return tell("The Trash was not emptied.", "Finderp is still working on files. Try again when it has finished.") }
        var failure: EmptyTrashError?
        do { try await emptier.empty() } catch { failure = error as? EmptyTrashError ?? .failed(error.localizedDescription) }
        switch failure {
        case .notAllowed:
            return tell("Finderp isn’t allowed to ask Finder to empty the Trash.", "In System Settings, under Privacy & Security, choose Automation and turn on Finder for Finderp.")
        case .cancelled: return
        case .failed(let reason): tell("Finder could not empty the Trash.", reason)
        case nil: break
        }
        // Undoing these would find nothing to put back.
        undoable.removeAll(where: \.needsTrash)
        redoable.removeAll(where: \.needsTrash)
        let change = Change(folders: [trash.folder.standardizedFileURL.path], relocations: [], emptiedTrash: failure == nil)
        NotificationCenter.default.post(name: .filesDidChange, object: self, userInfo: ["change": change])
    }

    // MARK: Ejecting

    /// Whether a disk that is gone was ejected here, and not lost.
    func wasEjected(_ disk: URL) -> Bool { ejected.contains(disk.standardizedFileURL.path) }
    func diskAppeared(_ disk: URL) { ejected.remove(disk.standardizedFileURL.path) }

    /// Ejects each disk, after asking if others would go with it.
    func eject(_ disks: [URL]) async {
        var gone: Set<String> = []
        for disk in disks {
            let path = disk.standardizedFileURL.path, name = "“\(disk.displayName)”"
            guard !gone.contains(path), ejecting.insert(path).inserted else { continue }
            defer { ejecting.remove(path) }
            let others = await ejector.neighbours(disk)
            let mounted = MountedDisks.current()
            if ([disk] + others).contains(where: { disk in jobs.contains { $0.operation.uses(disk, mounted) } }) {
                tell("\(name) is in use, so it was not ejected.", "Finderp is still working on files there. Try again when it has finished.")
                continue
            }
            let unexpected = others.filter { other in !disks.contains { $0.standardizedFileURL.path == other.standardizedFileURL.path } }
            if !unexpected.isEmpty {
                let names = ListFormatter.localizedString(byJoining: unexpected.map { "“\($0.displayName)”" })
                guard confirm("Ejecting \(name) also ejects \(names).", "They are parts of the same disk.", "Eject All") else { continue }
            }
            // Before it goes, because macOS says so while this is still waiting.
            let going = Set(([disk] + others).map(\.standardizedFileURL.path))
            ejected.formUnion(going)
            do {
                try await ejector.eject(disk)
                gone.formUnion(others.map(\.standardizedFileURL.path))
            } catch {
                ejected.subtract(going)
                switch error as? EjectError {
                case .inUse(let app?): tell("\(name) is in use, so it was not ejected.", "“\(app)” is using it. Quit it or close its files, then try again.")
                case .inUse(nil): tell("\(name) is in use, so it was not ejected.", "Close any files that are open on it, then try again.")
                case .startupDisk: tell("\(name) can’t be ejected.", "The Mac is running from it.")
                case .failed(let reason): tell("\(name) could not be ejected.", reason)
                case nil: tell("\(name) could not be ejected.", error.localizedDescription)
                }
            }
        }
    }

    // MARK: Running

    private func perform(_ operation: FileOperation) async -> FileOperationResult {
        let job = FileJob(operation)
        jobs.append(job)
        let showing = Task { [progressDelay] in
            try? await Task.sleep(for: progressDelay)
            guard !Task.isCancelled else { return }
            job.isShown = true
            onJobsChange?()
        }
        let hasMore = operation.itemCount > 1
        let task = Task { [queue] in
            await queue.run(operation, onProgress: { progress in
                // Unlike tasks, these are sure to arrive in order.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        job.progress = progress
                        if job.isShown { self.onJobsChange?() }
                    }
                }
            }, onConflict: { conflict in
                // Read here, away from the main thread.
                let question = ConflictQuestion(conflict: conflict, source: try? FileItem(url: conflict.source),
                                                existing: try? FileItem(url: conflict.existing), hasMore: hasMore)
                return await self.ask(question)
            })
        }
        job.cancel = { task.cancel() }
        let result = await task.value
        showing.cancel()
        jobs.removeAll { $0 === job }
        if job.isShown { onJobsChange?() }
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

extension UndoRecord.Action {
    var title: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move"
        case .duplicate: "Duplicate"
        case .makeAlias: "Make Alias"
        case .rename: "Rename"
        case .newFolder: "New Folder"
        case .trash: "Move to Trash"
        case .label: "Label"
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
        case .label: "labelled"
        case .undo: "put back"
        }
    }
}
