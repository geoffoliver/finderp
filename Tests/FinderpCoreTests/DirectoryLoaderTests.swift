import Foundation
import Synchronization
import Testing
@testable import FinderpCore

@Suite struct DirectoryLoaderTests {
    func names(_ url: URL, showHidden: Bool = false) async throws -> [String] {
        try await DirectoryLoader(showHidden: showHidden).loadAll(url).map(\.name).sorted()
    }

    @Test func hiddenFilesAreLeftOutUnlessAskedFor() async throws {
        let t = try TemporaryFolder()
        try t.file("seen.txt")
        try t.file(".unseen")
        #expect(try await names(t.url) == ["seen.txt"])
        #expect(try await names(t.url, showHidden: true) == [".unseen", "seen.txt"])
    }

    @Test func packagesAreNotFolders() async throws {
        let t = try TemporaryFolder()
        try t.folder("Thing.app/Contents")
        try t.folder("Plain")
        let items = try await DirectoryLoader().loadAll(t.url)
        #expect(items.first { $0.url.lastPathComponent == "Thing.app" }?.kind == .application)
        #expect(items.first { $0.name == "Plain" }?.kind == .folder)
    }

    @Test func aliasesAndBrokenLinksAreListedAsAliases() async throws {
        let t = try TemporaryFolder()
        let target = try t.file("target.txt")
        try t.symlink("link", to: "target.txt")
        try t.symlink("broken", to: "/nonexistent/finderp")
        try t.finderAlias("alias", to: target)
        let items = try await DirectoryLoader().loadAll(t.url)
        #expect(Set(items.filter(\.isAlias).map(\.name)) == ["link", "broken", "alias"])
    }

    @Test func fileDetailsAreRead() async throws {
        let t = try TemporaryFolder()
        try t.file("five.bin", bytes: 5)
        let item = try #require(try await DirectoryLoader().loadAll(t.url).first)
        #expect(item.size == 5)
        #expect(item.modified != nil)
        #expect(item.kind == .document)
        #expect(!item.kindDescription.isEmpty)
    }

    @Test func unreadableFolderThrowsInsteadOfLookingEmpty() async throws {
        let t = try TemporaryFolder()
        let locked = try t.folder("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        await #expect(throws: (any Error).self) { try await DirectoryLoader().loadAll(locked) }
    }

    @Test func missingFolderAndPlainFileThrow() async throws {
        let t = try TemporaryFolder()
        let file = try t.file("file")
        await #expect(throws: (any Error).self) { try await DirectoryLoader().loadAll(t.url.appendingPathComponent("nope")) }
        await #expect(throws: (any Error).self) { try await DirectoryLoader().loadAll(file) }
    }

    @Test func emptyFolderLoads() async throws {
        let t = try TemporaryFolder()
        #expect(try await DirectoryLoader().loadAll(t.url).isEmpty)
        withExtendedLifetime(t) {}
    }

    @Test func tenThousandItemsArriveInBatches() async throws {
        let t = try TemporaryFolder()
        for i in 0..<10_000 { #expect(FileManager.default.createFile(atPath: t.url.path + "/f\(i)", contents: nil)) }
        var batches = 0, total = 0
        for try await batch in DirectoryLoader(batchSize: 500).load(t.url) { batches += 1; total += batch.count }
        #expect(total == 10_000)
        #expect(batches >= 20)
    }

    @Test func cancellingStopsReading() async throws {
        let t = try TemporaryFolder()
        for i in 0..<200 { try t.file("f\(i)") }
        let reads = Mutex(0)
        let loader = DirectoryLoader(batchSize: 1) { url in
            reads.withLock { $0 += 1 }
            usleep(5_000)
            return try FileItem(url: url)
        }
        let task = Task { for try await _ in loader.load(t.url) {} }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        _ = await task.result
        try await Task.sleep(for: .milliseconds(50))
        let afterCancel = reads.withLock { $0 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(reads.withLock { $0 } == afterCancel)
        #expect(afterCancel < 200)
    }

    /// The hidden link to Safari must not take the place of the real one.
    @Test(arguments: [false, true]) func applicationsFolderIncludesSystemApplications(showHidden: Bool) async throws {
        let items = try await DirectoryLoader(showHidden: showHidden).loadAll(URL(fileURLWithPath: "/Applications"))
        let paths = items.map(\.url.path)
        #expect(paths.contains("/System/Applications/Calculator.app"))
        #expect(paths.filter { $0.hasSuffix("/Utilities") } == ["/Applications/Utilities"])
        let safari = items.filter { $0.url.lastPathComponent == "Safari.app" }
        #expect(safari.map(\.kind) == [.application])
    }
    @Test func theComputerListsOnlyDisks() async throws {
        let items = try await DirectoryLoader().loadAll(FolderPath.computer)
        let startup = try #require(items.first { $0.url.path == "/" })
        #expect(startup.kind == .folder && !startup.isAlias)
        #expect(startup.name == FileManager.default.displayName(atPath: "/"))
        #expect(items.filter { !$0.isVolume }.isEmpty)
    }
}
