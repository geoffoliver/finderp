import Foundation
import Synchronization
import Testing
@testable import FinderpCore

/// A queue whose Trash is a folder inside the test's own folder.
struct Bench {
    let t: TemporaryFolder
    let trash: URL
    let queue: FileOperationQueue

    init(hasTrash: Bool = true) throws {
        let t = try TemporaryFolder()
        let trash = try t.folder("Trash")
        self.t = t
        self.trash = trash
        queue = FileOperationQueue(trash: TrashCan(
            move: { url in
                guard hasTrash else { throw CocoaError(.featureUnsupported) }
                let place = trash.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
                let new = place.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: new)
                return new
            },
            exists: { _ in hasTrash }), progressInterval: .zero)
    }

    @discardableResult
    func write(_ path: String, _ text: String = "text") throws -> URL {
        let url = t.url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    func read(_ path: String) -> String? { try? String(contentsOf: t.url.appendingPathComponent(path), encoding: .utf8) }
    func url(_ path: String) -> URL { t.url.appendingPathComponent(path) }

    /// Every name in a folder, including hidden ones, so leftovers are noticed.
    func list(_ path: String) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url(path).path).sorted() }
    func trashed() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)
            .flatMap { try FileManager.default.contentsOfDirectory(atPath: $0.path) }.sorted()
    }

    func run(_ operation: FileOperation, answer: ConflictAnswer = ConflictAnswer(.stop)) async -> FileOperationResult {
        await queue.run(operation, onConflict: { _ in answer })
    }
}

@Suite struct FileOperationTests {
    // MARK: Copying

    @Test func copiesFilesFoldersAndLinks() async throws {
        let b = try Bench()
        try b.write("from/folder/deep/a", "A")
        try b.write("from/b", "B")
        try b.t.symlink("from/link", to: "nowhere")
        try b.t.folder("to")
        let sources = ["from/folder", "from/b", "from/link"].map(b.url)
        let result = await b.run(.copy(sources, into: b.url("to")))
        #expect(result.failures.isEmpty)
        #expect(result.created.map(\.lastPathComponent) == ["folder", "b", "link"])
        #expect(try b.list("to") == ["b", "folder", "link"])
        #expect(b.read("to/folder/deep/a") == "A")
        #expect(b.read("from/b") == "B")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: b.url("to/link").path) == "nowhere")
    }

    @Test func copyKeepsTagsAndDates() async throws {
        let b = try Bench()
        var file = try b.write("a")
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        try (file as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
        var values = URLResourceValues()
        values.contentModificationDate = date
        try file.setResourceValues(values)
        try b.t.folder("to")
        _ = await b.run(.copy([file], into: b.url("to")))
        let copy = try FileItem(url: b.url("to/a"))
        #expect(copy.tags == ["Red"])
        #expect(copy.modified == date)
    }

    @Test func copyingIntoTheSameFolderMakesACopy() async throws {
        let b = try Bench()
        let file = try b.write("in/a.txt")
        _ = await b.run(.copy([file], into: b.url("in")))
        #expect(try b.list("in") == ["a copy.txt", "a.txt"])
    }

    @Test func aFolderCannotGoInsideItself() async throws {
        let b = try Bench()
        try b.write("a/b/c")
        try b.t.symlink("link", to: "a/b")
        for operation in [FileOperation.copy([b.url("a")], into: b.url("a/b")), .move([b.url("a")], into: b.url("a")),
                          .move([b.url("a")], into: b.url("link"))] {
            let result = await b.run(operation)
            #expect(result.failures.map(\.error) == [.insideItself(name: "a")])
        }
        #expect(try b.list("a/b") == ["c"])
    }

    @Test func oneFailureDoesNotStopTheOthers() async throws {
        let b = try Bench()
        try b.write("from/good")
        try b.t.folder("to")
        let result = await b.run(.copy([b.url("from/missing"), b.url("from/good")], into: b.url("to")))
        #expect(result.failures.map(\.error) == [.missing(name: "missing")])
        #expect(try b.list("to") == ["good"])
    }

    @Test func aFolderThatCannotBeFullyReadLeavesNothingBehind() async throws {
        let b = try Bench()
        let locked = try b.write("from/folder/a"), secret = try b.write("from/folder/b")
        #expect(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(locked.path, 0) }
        #expect(chmod(secret.path, 0) == 0)
        try b.t.folder("to")
        let result = await b.run(.copy([b.url("from/folder")], into: b.url("to")))
        #expect(result.failures.map(\.error) == [.notPermitted(name: "b")])
        #expect(try b.list("to").isEmpty)
    }

    @Test func lockedItemsCanBeCopiedAndStayLocked() async throws {
        let b = try Bench()
        let file = try b.write("from/a")
        #expect(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0)
        try b.t.folder("to")
        let result = await b.run(.copy([file], into: b.url("to")))
        #expect(result.failures.isEmpty)
        #expect(try b.url("to/a").resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable == true)
        chflags(file.path, 0)
        chflags(b.url("to/a").path, 0)
    }

    /// The Mac's own folders, such as Documents, have a rule like this.
    @Test func itemsWithARuleAgainstDeletingCanBeCopied() async throws {
        let b = try Bench()
        try b.write("from/folder/a")
        let chmod = try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["+a", "everyone deny delete", b.url("from/folder").path])
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
        try b.t.folder("to")
        let result = await b.run(.copy([b.url("from/folder")], into: b.url("to")))
        #expect(result.failures.isEmpty)
        #expect(b.read("to/folder/a") == "text")
        // The copy itself can be moved away again.
        try FileManager.default.removeItem(at: b.url("to/folder"))
        _ = try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["-N", b.url("from/folder").path]).waitUntilExit()
    }

    // MARK: Conflicts

    func conflict(_ choice: ConflictChoice, move: Bool = false, hasTrash: Bool = true) async throws -> (Bench, FileOperationResult) {
        let b = try Bench(hasTrash: hasTrash)
        try b.write("from/a", "new"); try b.write("from/b", "new b")
        try b.write("to/a", "old")
        let sources = [b.url("from/a"), b.url("from/b")]
        let operation: FileOperation = move ? .move(sources, into: b.url("to")) : .copy(sources, into: b.url("to"))
        return (b, await b.run(operation, answer: ConflictAnswer(choice)))
    }

    @Test(arguments: [false, true]) func keepBoth(move: Bool) async throws {
        let (b, result) = try await conflict(.keepBoth, move: move)
        #expect(result.failures.isEmpty)
        #expect(try b.list("to") == ["a", "a copy", "b"])
        #expect(b.read("to/a") == "old")
        #expect(b.read("to/a copy") == "new")
    }
    @Test(arguments: [false, true]) func replaceMovesTheOldItemToTheTrash(move: Bool) async throws {
        let (b, result) = try await conflict(.replace, move: move)
        #expect(result.failures.isEmpty)
        #expect(try b.list("to") == ["a", "b"])
        #expect(b.read("to/a") == "new")
        #expect(try b.trashed() == ["a"])
    }
    @Test(arguments: [false, true]) func skip(move: Bool) async throws {
        let (b, result) = try await conflict(.skip, move: move)
        #expect(result.skipped == [b.url("from/a")])
        #expect(b.read("to/a") == "old")
        #expect(b.read("from/a") == "new")
        #expect(b.read("to/b") == "new b")
    }
    @Test(arguments: [false, true]) func stopLeavesTheRest(move: Bool) async throws {
        let (b, result) = try await conflict(.stop, move: move)
        #expect(result.wasCancelled)
        #expect(try b.list("to") == ["a"])
        #expect(b.read("to/a") == "old")
        #expect(try b.list("from") == ["a", "b"])
    }
    @Test func replaceWorksWithoutATrash() async throws {
        let (b, result) = try await conflict(.replace, hasTrash: false)
        #expect(result.failures.isEmpty)
        #expect(try b.list("to") == ["a", "b"])
        #expect(b.read("to/a") == "new")
    }

    @Test func theQuestionSaysWhatIsInTheWay() async throws {
        let b = try Bench(hasTrash: false)
        try b.write("from/a"); try b.write("to/a")
        let asked = Mutex<[FileConflict]>([])
        _ = await b.queue.run(.copy([b.url("from/a")], into: b.url("to")), onConflict: { conflict in
            asked.withLock { $0.append(conflict) }
            return ConflictAnswer(.skip)
        })
        #expect(asked.withLock { $0 } == [FileConflict(source: b.url("from/a"), existing: b.url("to/a"), hasTrash: false)])
    }

    @Test func oneAnswerCanCoverEveryConflict() async throws {
        let b = try Bench()
        for name in ["a", "b", "c"] { try b.write("from/\(name)", "new"); try b.write("to/\(name)", "old") }
        let count = Mutex(0)
        let result = await b.queue.run(.copy(["a", "b", "c"].map { b.url("from/\($0)") }, into: b.url("to")), onConflict: { _ in
            count.withLock { $0 += 1 }
            return ConflictAnswer(.replace, forAll: true)
        })
        #expect(result.created.count == 3)
        #expect(count.withLock { $0 } == 1)
    }

    @Test func replacingPutsTheOldItemBackIfTheMoveFails() async throws {
        let b = try Bench()
        try b.write("from/a", "new"); try b.write("to/a", "old")
        #expect(chmod(b.url("from").path, 0o555) == 0)
        defer { chmod(b.url("from").path, 0o755) }
        let result = await b.run(.move([b.url("from/a")], into: b.url("to")), answer: ConflictAnswer(.replace))
        #expect(result.failures.map(\.error) == [.notPermitted(name: "a")])
        #expect(b.read("to/a") == "old")
        #expect(b.read("from/a") == "new")
        #expect(result.undo == nil)
    }

    @Test func aFolderCannotReplaceTheOneItIsIn() async throws {
        let b = try Bench()
        try b.write("a/a/deep", "keep")
        for operation in [FileOperation.move([b.url("a/a")], into: b.t.url), .copy([b.url("a/a")], into: b.t.url)] {
            let result = await b.run(operation, answer: ConflictAnswer(.replace))
            #expect(result.failures.map(\.error) == [.containsOriginal(name: "a")])
        }
        #expect(b.read("a/a/deep") == "keep")
    }

    @Test func cancellingDuringAQuestionEndsIt() async throws {
        let b = try Bench()
        try b.write("from/a", "new"); try b.write("to/a", "old")
        let (asked, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            await b.queue.run(.copy([b.url("from/a")], into: b.url("to")), onConflict: { _ in
                signal.yield()
                try? await Task.sleep(for: .seconds(3600))
                return ConflictAnswer(.replace)
            })
        }
        for await _ in asked { break }
        task.cancel()
        #expect(await task.value.wasCancelled)
        #expect(b.read("to/a") == "old")
    }

    @Test func aNameTakenDuringTheCopyIsNotOverwritten() async throws {
        let b = try Bench()
        try b.write("from/a", "new")
        try b.t.folder("to")
        let late = b.url("to/a")
        let result = await b.queue.run(.copy([b.url("from/a")], into: b.url("to")), onProgress: { p in
            if p.completedBytes > 0, !FileManager.default.fileExists(atPath: late.path) { try? Data("late".utf8).write(to: late) }
        }, onConflict: { _ in ConflictAnswer(.keepBoth) })
        #expect(result.created.map(\.lastPathComponent) == ["a copy"])
        #expect(b.read("to/a") == "late")
        #expect(b.read("to/a copy") == "new")
    }

    // MARK: Moving

    @Test func movingWithinAFolderDoesNothing() async throws {
        let b = try Bench()
        let file = try b.write("in/a")
        let result = await b.run(.move([file], into: b.url("in")), answer: ConflictAnswer(.replace))
        #expect(result == FileOperationResult())
        #expect(b.read("in/a") == "text")
    }
    @Test func aFolderBringsItsSelectedContentsWithIt() async throws {
        let b = try Bench()
        try b.write("from/f/a")
        try b.t.folder("to")
        let result = await b.run(.move([b.url("from/f/a"), b.url("from/f")], into: b.url("to")))
        #expect(result.failures.isEmpty)
        #expect(try b.list("to") == ["f"])
        #expect(b.read("to/f/a") == "text")
    }
    @Test func lockedItemsAreNotMoved() async throws {
        let b = try Bench()
        let file = try b.write("from/a")
        chflags(file.path, UInt32(UF_IMMUTABLE))
        defer { chflags(file.path, 0) }
        try b.t.folder("to")
        let result = await b.run(.move([file], into: b.url("to")))
        #expect(result.failures.map(\.error) == [.locked(name: "a")])
    }
    @Test func theDestinationMustBeAFolder() async throws {
        let b = try Bench()
        let file = try b.write("a"), other = try b.write("b")
        #expect(await b.run(.move([file], into: other)).failures.map(\.error) == [.notAFolder(name: "b")])
        #expect(await b.run(.copy([file], into: b.url("gone"))).failures.map(\.error) == [.missing(name: "gone")])
        #expect(b.read("b") == "text")
    }

    // MARK: Small operations

    @Test func duplicateAliasAndNewFolder() async throws {
        let b = try Bench()
        let file = try b.write("in/a.txt")
        _ = await b.run(.duplicate([file]))
        _ = await b.run(.makeAlias([file]))
        _ = await b.run(.newFolder(in: b.url("in")))
        let second = await b.run(.newFolder(in: b.url("in")))
        #expect(second.created.map(\.lastPathComponent) == ["untitled folder 2"])
        #expect(try b.list("in") == ["a copy.txt", "a.txt", "a.txt alias", "untitled folder", "untitled folder 2"])
        #expect(try ItemOpener.target(for: b.url("in/a.txt alias")) == .launch(file.standardizedFileURL))
    }

    @Test func duplicatingAnApplicationKeepsItsExtension() async throws {
        let b = try Bench()
        try b.write("in/Thing.app/Contents/x")
        #expect(await b.run(.duplicate([b.url("in/Thing.app")])).created.map(\.lastPathComponent) == ["Thing copy.app"])
    }

    @Test func rename() async throws {
        let b = try Bench()
        let file = try b.write("in/a"), other = try b.write("in/b", "other")
        #expect(await b.run(.rename(file, to: "b")).failures.map(\.error) == [.nameTaken(name: "b")])
        #expect(b.read("in/b") == "other")
        #expect(await b.run(.rename(other, to: "b")) == FileOperationResult())
        #expect(await b.run(.rename(file, to: "A")).failures.isEmpty)
        #expect(try b.list("in") == ["A", "b"])
        #expect(await b.run(.rename(b.url("in/A"), to: "x:y")).failures.map(\.error) == [.badName("A name can’t contain a colon (:).")])
    }

    @Test func trash() async throws {
        let b = try Bench()
        let result = await b.run(.trash([try b.write("in/a"), try b.write("in/b")]))
        #expect(result.failures.isEmpty)
        #expect(try b.list("in").isEmpty)
        #expect(try b.trashed() == ["a", "b"])
    }
    @Test func withoutATrashNothingIsDeletedUntilAsked() async throws {
        let b = try Bench(hasTrash: false)
        let file = try b.write("in/a")
        let result = await b.run(.trash([file]))
        #expect(result.withoutTrash == [file])
        #expect(b.read("in/a") == "text")
        let deleted = await b.run(.deletePermanently([file]))
        #expect(deleted.failures.isEmpty)
        #expect(deleted.undo == nil)
        #expect(try b.list("in").isEmpty)
    }

    // MARK: Undo

    /// Paths and contents of everything outside the Trash.
    func snapshot(_ b: Bench) throws -> [String: String] {
        var all: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: b.t.url.path) where !path.hasPrefix("Trash") {
            all[path] = b.read(path) ?? "folder"
        }
        return all
    }

    @Test(arguments: ["copy", "move", "duplicate", "alias", "rename", "new", "trash"])
    func undoAndRedo(_ which: String) async throws {
        let b = try Bench()
        let a = try b.write("from/a", "new"), other = try b.write("from/b", "b")
        try b.write("to/a", "old")
        let operation: FileOperation = switch which {
        case "copy": .copy([a, other], into: b.url("to"))
        case "move": .move([a, other], into: b.url("to"))
        case "duplicate": .duplicate([a, other])
        case "alias": .makeAlias([a])
        case "rename": .rename(a, to: "c")
        case "new": .newFolder(in: b.url("to"))
        default: .trash([a, other])
        }
        let before = try snapshot(b)
        let done = await b.run(operation, answer: ConflictAnswer(.replace))
        let after = try snapshot(b)
        #expect(before != after)
        let undone = await b.run(.undo(try #require(done.undo)))
        #expect(undone.failures.isEmpty)
        #expect(try snapshot(b) == before)
        let redone = await b.run(.undo(try #require(undone.undo)))
        #expect(redone.failures.isEmpty)
        #expect(try snapshot(b) == after)
        #expect(redone.undo?.action == done.undo?.action)
    }

    @Test func undoNeverOverwrites() async throws {
        let b = try Bench()
        let a = try b.write("in/a", "first")
        let done = await b.run(.rename(a, to: "b"))
        try b.write("in/a", "second")
        let undone = await b.run(.undo(try #require(done.undo)))
        #expect(undone.failures.map(\.error) == [.nameTaken(name: "a")])
        #expect(b.read("in/a") == "second")
        #expect(b.read("in/b") == "first")
    }
}
