import AppKit
import Synchronization
import Testing
@testable import Finderp
@testable import FinderpCore

/// Long operations: progress, stopping, conflicts, and what else can be done meanwhile.
extension WindowTests { @MainActor @Suite(.serialized) final class FileJobTests {
    let base: URL, commands: FileCommands
    /// While locked, moving anything to the pretend Trash waits.
    let gate = DispatchSemaphore(value: 0)
    var told: [String] = []

    init() throws {
        _ = NSApplication.shared
        base = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        for name in ["from/Folder", "to/Folder", "Trash"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let trash = base.appendingPathComponent("Trash")
        commands = FileCommands(queue: FileOperationQueue(trash: TrashCan(
            move: { [gate] url in
                if url.lastPathComponent.hasPrefix("slow") { gate.wait() }
                let new = trash.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: new)
                return new
            }, exists: { _ in true }), progressInterval: .zero))
        commands.progressDelay = .milliseconds(50)
        commands.tell = { [weak self] message, _ in self?.told.append(message) }
        commands.ask = { question in Issue.record("asked about \(question.conflict.existing)"); return ConflictAnswer(.stop) }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    @discardableResult func write(_ path: String, _ text: String = "text") throws -> URL {
        let url = base.appendingPathComponent(path)
        try Data(text.utf8).write(to: url)
        return url
    }
    func read(_ path: String) -> String? { try? String(contentsOf: base.appendingPathComponent(path), encoding: .utf8) }
    func url(_ path: String) -> URL { base.appendingPathComponent(path) }
    func list(_ path: String) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url(path).path).sorted() }
    func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }

    /// `performClick` tracks the mouse, which would end the tests.
    func press(_ button: NSButton?) { button?.sendAction(button?.action, to: button?.target) }

    // MARK: Progress

    @Test func onlyLongOperationsAreShown() async throws {
        commands.progressDelay = .milliseconds(400)
        var most = 0
        commands.onJobsChange = { [weak self] in most = max(most, self?.commands.shownJobs.count ?? 0) }
        _ = await commands.run(.copy([try write("from/a")], into: url("to")))
        try await Task.sleep(for: .milliseconds(500))
        #expect(most == 0)
        commands.progressDelay = .milliseconds(50)
        let slow = Task { await commands.run(.trash([try! write("from/slow")])) }
        try await wait("not shown") { most == 1 }
        #expect(commands.shownJobs.first?.title == "Moving “slow” to the Trash")
        gate.signal()
        _ = await slow.value
        #expect(commands.shownJobs.isEmpty)
    }

    @Test func titlesSayWhatIsHappening() {
        let one = [url("from/a")], two = [url("from/a"), url("from/b")], to = url("to")
        #expect(FileJob(.copy(one, into: to)).title == "Copying “a” to “to”")
        #expect(FileJob(.move(two, into: to)).title == "Moving 2 items to “to”")
        #expect(FileJob(.duplicate(one)).title == "Duplicating “a”")
        #expect(FileJob(.deletePermanently(two)).title == "Deleting 2 items")
    }

    @Test func detailsCountBytesWhenThereAreAnyAndItemsOtherwise() {
        let job = FileJob(.copy([url("a")], into: url("to")))
        #expect(job.fraction == nil && job.detail == "Preparing…")
        job.progress = FileOperationProgress(completedBytes: 250_000, totalBytes: 1_000_000, completedItems: 1, totalItems: 3, itemName: "b:c")
        #expect(job.fraction == 0.25 && job.detail == "b/c — 250 KB of 1 MB")
        job.progress = FileOperationProgress(completedItems: 1, totalItems: 4, itemName: "d")
        #expect(job.fraction == 0.25 && job.detail == "d — 2 of 4")
        job.stop()
        #expect(job.detail == "Stopping…")
    }

    @Test func progressReachesTheJob() async throws {
        let files = try ["slow a", "slow b"].map { try write("from/\($0)") }
        let running = Task { await commands.run(.trash(files)) }
        try await wait("no progress") { self.commands.shownJobs.first?.progress?.itemName == "slow a" }
        gate.signal()
        try await wait("no more progress") { self.commands.shownJobs.first?.progress?.itemName == "slow b" }
        #expect(commands.shownJobs.first?.progress?.completedItems == 1)
        gate.signal()
        _ = await running.value
    }

    @Test func stoppingKeepsWhatIsDoneAndCanBeUndone() async throws {
        let files = try ["slow a", "slow b"].map { try write("from/\($0)") }
        let running = Task { await commands.run(.trash(files)) }
        try await wait("not shown") { self.commands.shownJobs.first?.progress?.itemName == "slow a" }
        commands.shownJobs.first?.stop()
        gate.signal()
        #expect(await running.value.wasCancelled)
        #expect(try list("from") == ["Folder", "slow b"])
        #expect(told.isEmpty && commands.undoTitle == "Undo Move to Trash")
    }

    @Test func theProgressWindowComesAndGoes() async throws {
        let c = ProgressWindowController(commands: commands)
        #expect(c.window?.isVisible != true)
        let running = Task { await commands.run(.trash([try! write("from/slow")])) }
        try await wait("no window") { c.window?.isVisible == true }
        #expect(c.rows.map(\.titleText) == ["Moving “slow” to the Trash"])
        #expect(c.window?.isKeyWindow == false)
        try await WindowTests.snapshot(c, "progress")
        press(c.rows.first?.stopButton)
        #expect(c.rows.first?.stopButton.isEnabled == false)
        gate.signal()
        _ = await running.value
        try await wait("window left") { c.window?.isVisible == false }
    }

    // MARK: Undo meanwhile

    @Test func undoWorksDuringALongOperationButNotAShortOne() async throws {
        commands.progressDelay = .milliseconds(200)
        _ = await commands.run(.newFolder(in: url("to")))
        let running = Task { await commands.run(.trash([try! write("from/slow")])) }
        try await wait("never started") { self.commands.isRunning }
        // It could still finish at any moment, and then be what Undo means.
        #expect(!commands.canUndo)
        try await wait("not shown") { !self.commands.shownJobs.isEmpty }
        #expect(commands.canUndo && commands.undoTitle == "Undo New Folder")
        _ = await commands.undo()
        #expect(try list("to") == ["Folder"])
        gate.signal()
        _ = await running.value
        #expect(commands.undoTitle == "Undo Move to Trash" && commands.redoTitle == nil)
    }

    /// The next undo may depend on this one.
    @Test func undoingTakesTurnsHoweverLongItTakes() async throws {
        _ = await commands.run(.rename(try write("from/a"), to: "b"))
        _ = await commands.run(.copy([url("from/b")], into: url("to")))
        _ = await commands.run(.rename(url("to/b"), to: "slow"))
        _ = await commands.undo()
        _ = await commands.run(.copy([try write("from/slow")], into: url("to")))
        let undoing = Task { await commands.undo() }
        try await wait("not shown") { !self.commands.shownJobs.isEmpty }
        #expect(commands.shownJobs.first?.title == "Undoing Copy")
        #expect(!commands.canUndo && !commands.canRedo)
        gate.signal()
        _ = await undoing.value
        #expect(commands.canUndo && commands.canRedo)
    }

    // MARK: Conflicts

    @Test func conflictsAreAskedAboutWithDetails() async throws {
        let source = try write("from/a", "newer"), existing = try write("to/a", "old")
        var asked: [ConflictQuestion] = []
        commands.ask = { asked.append($0); return ConflictAnswer(.keepBoth) }
        let result = await commands.run(.copy([source], into: url("to")))
        #expect(result.created.map(\.lastPathComponent) == ["a copy"])
        let question = try #require(asked.first)
        #expect(asked.count == 1 && question.conflict.source == source && question.conflict.existing.path == existing.path)
        #expect(question.source?.size == 5 && question.existing?.size == 3 && !question.hasMore)
    }

    @Test func oneAnswerCanCoverTheRest() async throws {
        let sources = try ["a", "b", "c"].map { try write("from/\($0)", "new") }
        for name in ["a", "b"] { try write("to/\(name)", "old") }
        var asked = 0
        commands.ask = { asked += 1; #expect($0.hasMore); return ConflictAnswer(.replace, forAll: true) }
        _ = await commands.run(.move(sources, into: url("to")))
        #expect(asked == 1 && read("to/a") == "new" && read("to/b") == "new")
        #expect(try list("Trash").count == 2)
    }

    func question(_ name: String, hasMore: Bool = false, hasTrash: Bool = true) -> ConflictQuestion {
        let conflict = FileConflict(source: url("from/\(name)"), existing: url("to/\(name)"), hasTrash: hasTrash)
        return ConflictQuestion(conflict: conflict, source: try? FileItem(url: conflict.source), existing: try? FileItem(url: conflict.existing), hasMore: hasMore)
    }

    @Test(arguments: [("Keep Both", ConflictChoice.keepBoth), ("Replace", .replace), ("Skip", .skip), ("Stop", .stop)])
    func theConflictWindowAnswers(title: String, choice: ConflictChoice) async throws {
        try write("from/a"); try write("to/a")
        let c = ConflictWindowController(question("a", hasMore: true))
        let answer = Task { await c.ask() }
        try await wait("no window") { c.window?.isVisible == true }
        #expect(c.messageText == "An item named “a” already exists in “to”.")
        if choice == .replace { c.forAll.state = .on; try await WindowTests.snapshot(c, "conflict") }
        press(c.buttons.first { $0.title == title })
        let result = await answer.value
        #expect(result.choice == choice && result.forAll == (choice == .replace))
        #expect(c.window?.isVisible == false)
    }

    @Test func theConflictWindowWarnsAboutWhatReplacingDoes() throws {
        try write("from/a"); try write("to/a")
        let file = ConflictWindowController(question("a"))
        #expect(file.forAll.isHidden && file.warningText == "Replace moves the existing item to the Trash.")
        #expect(ConflictWindowController(question("a", hasTrash: false)).warningText == "This disk has no Trash, so Replace deletes the existing item for good.")
        #expect(ConflictWindowController(question("Folder")).warningText.hasPrefix("Replace swaps the whole folder. Nothing is merged. "))
        // Return must not destroy anything.
        #expect(file.buttons.filter { $0.keyEquivalent == "\r" }.map(\.title) == ["Keep Both"])
        #expect(file.buttons.filter { $0.keyEquivalent == "\u{1B}" }.map(\.title) == ["Stop"])
    }

    @Test func stoppingTheOperationClosesItsQuestion() async throws {
        let source = try write("from/a"); try write("to/a", "old")
        var window: ConflictWindowController?
        commands.ask = { question in
            let c = ConflictWindowController(question)
            window = c
            return await c.ask()
        }
        let running = Task { await commands.run(.copy([source], into: url("to"))) }
        try await wait("not asked") { window?.window?.isVisible == true && !self.commands.shownJobs.isEmpty }
        commands.shownJobs.first?.stop()
        #expect(await running.value.wasCancelled)
        try await wait("window left") { window?.window?.isVisible == false }
        #expect(read("to/a") == "old")
    }

    // MARK: Quitting

    @Test func quittingAsksBeforeStoppingACopy() async throws {
        let source = try write("from/a"); try write("to/a", "old")
        var asked: [String] = []
        commands.confirm = { message, _, button in asked.append(message + button); return false }
        #expect(commands.mayQuit())
        commands.ask = { _ in try? await Task.sleep(for: .seconds(60)); return ConflictAnswer(.stop) }
        let running = Task { await commands.run(.copy([source], into: url("to"))) }
        try await wait("never started") { self.commands.isRunning }
        #expect(!commands.mayQuit() && commands.isRunning)
        #expect(asked == ["Finderp is still working on files.Stop and Quit"])
        commands.confirm = { _, _, _ in true }
        #expect(commands.mayQuit())
        await commands.finish()
        #expect(await running.value.wasCancelled)
        #expect(read("to/a") == "old" && read("from/a") == "text")
    }

    /// These take a moment, so quitting only waits.
    @Test func quittingDoesNotAskAboutShortOperations() async throws {
        commands.confirm = { message, _, _ in Issue.record("asked: \(message)"); return false }
        let running = Task { await commands.run(.trash([try! write("from/slow")])) }
        try await wait("never started") { self.commands.isRunning }
        #expect(commands.mayQuit())
        gate.signal()
        #expect(await running.value.failures.isEmpty)
        #expect(try list("from") == ["Folder"])
    }
} }
