import Foundation
import Synchronization
import Testing
@testable import FinderpCore

/// A small disk image, kept and mounted inside a test's own folder.
final class TemporaryDisk: Sendable {
    let url: URL
    private let folder: TemporaryFolder

    init(megabytes: Int) throws {
        folder = try TemporaryFolder()
        url = try folder.folder("Disk")
        let image = folder.url.appendingPathComponent("disk.dmg").path
        try Self.hdiutil("create", "-size", "\(megabytes)m", "-fs", "HFS+", "-volname", "FinderpTest", image)
        try Self.hdiutil("attach", image, "-nobrowse", "-mountpoint", url.path)
    }
    deinit { try? vanish() }
    /// Goes without warning, as a pulled cable or a lost server does.
    func vanish() throws { try Self.hdiutil("detach", url.path, "-force") }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "hdiutil \(arguments)"]) }
    }
}

/// Between two real disks. Each test has its own, so they can run together.
@Suite struct FileOperationDiskTests {
    func visible(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { ![".fseventsd", ".Trashes", ".DS_Store"].contains($0) }.sorted()
    }

    @Test func movesAndUndoes() async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 20)
        try b.write("from/folder/é/a", "A"); try b.write("from/folder/b", String(repeating: "b", count: 3_000_000))
        try b.t.symlink("from/folder/link", to: "b")
        let last = Mutex(FileOperationProgress())
        let done = await b.queue.run(.move([b.url("from/folder")], into: disk.url), onProgress: { p in last.withLock { $0 = p } })
        #expect(done.failures.isEmpty)
        #expect(try b.list("from").isEmpty)
        #expect(try visible(disk.url) == ["folder"])
        #expect(try String(contentsOf: disk.url.appendingPathComponent("folder/é/a"), encoding: .utf8) == "A")
        #expect(last.withLock { $0.totalBytes } == 3_000_001)
        #expect(last.withLock { $0.completedBytes } == 3_000_001)
        let undone = await b.run(.undo(try #require(done.undo)))
        #expect(undone.failures.isEmpty)
        #expect(b.read("from/folder/é/a") == "A")
        #expect(try visible(disk.url).isEmpty)
    }

    @Test(arguments: [false, true]) func cancellingLeavesTheOriginalAndNoPartialCopy(move: Bool) async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 40)
        for i in 0..<4 { try b.t.folder("from/folder"); try b.t.file("from/folder/\(i)", bytes: 5_000_000) }
        let sources = [b.url("from/folder")]
        let handle = Mutex<Task<FileOperationResult, Never>?>(nil)
        let (go, start) = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in go { break }
            return await b.queue.run(move ? .move(sources, into: disk.url) : .copy(sources, into: disk.url), onProgress: { p in
                if p.completedBytes > 6_000_000 { handle.withLock { $0?.cancel() } }
            })
        }
        handle.withLock { $0 = task }
        start.yield()
        let result = await task.value
        #expect(result.wasCancelled)
        #expect(result.failures.isEmpty)
        #expect(try b.list("from/folder").count == 4)
        #expect(try visible(disk.url).isEmpty)
    }

    /// The nearest thing here to pulling the network during a copy.
    @Test(arguments: [false, true]) func aDiskThatVanishesLeavesTheOriginal(move: Bool) async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 60), text = String(repeating: "x", count: 40_000_000)
        try b.write("big", text); try b.write("next", "next")
        let queue = FileOperationQueue(trash: .system, progressInterval: .zero), isGone = Mutex(false)
        let sources = [b.url("big"), b.url("next")]
        // Progress is reported by the thread that copies, so the copy waits for this.
        let result = await queue.run(move ? .move(sources, into: disk.url) : .copy(sources, into: disk.url), onProgress: { p in
            guard p.completedBytes > 0, p.completedBytes < 30_000_000, !isGone.withLock({ $0 }) else { return }
            isGone.withLock { $0 = true }
            do { try disk.vanish() } catch { Issue.record(error) }
        })
        #expect(isGone.withLock { $0 })
        #expect(result.failures.first?.url.lastPathComponent == "big" && result.failures.count == 2 && result.created.isEmpty)
        #expect(b.read("big") == text && b.read("next") == "next")
        #expect(try visible(disk.url).isEmpty)
    }

    @Test func aFullDiskLeavesTheOriginalAndNoPartialCopy() async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 10)
        try b.t.folder("from")
        // Random, so nothing can be stored as empty space.
        let random = try #require(try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/urandom")).read(upToCount: 20_000_000))
        try random.write(to: b.url("from/big"))
        let result = await b.run(.move([b.url("from/big")], into: disk.url))
        #expect(result.failures.map(\.error) == [.diskFull(name: "big")])
        #expect(try b.list("from") == ["big"])
        #expect(try visible(disk.url).isEmpty)
    }

    @Test func anOriginalThatCannotBeRemovedIsNotCopied() async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 10)
        let file = try b.write("from/a")
        chflags(file.path, UInt32(UF_IMMUTABLE))
        #expect(await b.run(.move([file], into: disk.url)).failures.map(\.error) == [.locked(name: "a")])
        chflags(file.path, 0)
        chmod(b.url("from").path, 0o555)
        #expect(await b.run(.move([file], into: disk.url)).failures.map(\.error) == [.notPermitted(name: "a")])
        chmod(b.url("from").path, 0o755)
        #expect(try visible(disk.url).isEmpty)
    }

    @Test func anOriginalThatChangesDuringTheMoveIsKept() async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 20)
        try b.t.folder("from/folder")
        try b.t.file("from/folder/1", bytes: 4_000_000)
        let late = b.url("from/folder/late")
        let result = await b.queue.run(.move([b.url("from/folder")], into: disk.url), onProgress: { p in
            if p.completedBytes > 0 { try? Data("late".utf8).write(to: late) }
        })
        #expect(result.failures.map(\.error) == [.changed(name: "folder")])
        #expect(b.read("from/folder/late") == "late")
        #expect(try visible(disk.url).isEmpty)
    }

    @Test func disksAreNeverMovedOrDeleted() async throws {
        let b = try Bench(), disk = try TemporaryDisk(megabytes: 10)
        let file = disk.url.appendingPathComponent("keep")
        try Data("keep".utf8).write(to: file)
        let holder = disk.url.deletingLastPathComponent()
        try b.t.folder("to")
        for operation in [FileOperation.move([disk.url], into: b.url("to")), .trash([disk.url]), .deletePermanently([disk.url]), .rename(disk.url, to: "x")] {
            #expect(await b.run(operation).failures.map(\.error) == [.isDisk(name: "Disk")])
        }
        #expect(await b.run(.deletePermanently([holder])).failures.map(\.error) == [.containsDisk(name: holder.lastPathComponent)])
        let other = try TemporaryDisk(megabytes: 10)
        #expect(await b.run(.move([holder], into: other.url)).failures.map(\.error) == [.containsDisk(name: holder.lastPathComponent)])
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(try b.list("to").isEmpty)
    }

    @Test func theRealTrashCanBeUndone() async throws {
        let disk = try TemporaryDisk(megabytes: 10)
        let file = disk.url.appendingPathComponent("a")
        try Data("a".utf8).write(to: file)
        let queue = FileOperationQueue()
        let done = await queue.run(.trash([file]))
        #expect(done.failures.isEmpty)
        #expect(done.withoutTrash.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let undone = await queue.run(.undo(try #require(done.undo)))
        #expect(undone.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}
