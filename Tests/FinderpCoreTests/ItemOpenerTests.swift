import Foundation
import Testing
@testable import FinderpCore

@Suite struct ItemOpenerTests {
    @Test func foldersBrowseAndEverythingElseLaunches() throws {
        let t = try TemporaryFolder()
        let folder = try t.folder("Folder"), app = try t.folder("Thing.app"), doc = try t.file("a.txt")
        #expect(try ItemOpener.target(for: folder) == .folder(folder.standardizedFileURL))
        #expect(try ItemOpener.target(for: app) == .launch(app.standardizedFileURL))
        #expect(try ItemOpener.target(for: doc) == .launch(doc.standardizedFileURL))
    }
    @Test func aliasChainsReachTheOriginal() throws {
        let t = try TemporaryFolder()
        let folder = try t.folder("Folder")
        let alias = try t.finderAlias("alias", to: folder)
        let link = try t.symlink("link", to: "alias")
        #expect(try ItemOpener.target(for: alias) == .folder(folder.standardizedFileURL))
        #expect(try ItemOpener.target(for: link) == .folder(folder.standardizedFileURL))
    }
    @Test func brokenAliasesAndLoopsFail() throws {
        let t = try TemporaryFolder()
        let gone = try t.file("gone")
        let alias = try t.finderAlias("alias", to: gone)
        try FileManager.default.removeItem(at: gone)
        try t.symlink("loopA", to: "loopB")
        let loop = try t.symlink("loopB", to: "loopA")
        let broken = try t.symlink("broken", to: "/nonexistent/finderp")
        for url in [alias, loop, broken] {
            #expect(throws: OpenError.originalNotFound(name: url.lastPathComponent)) { try ItemOpener.target(for: url) }
        }
    }
    @Test func deletedItemFails() throws {
        let t = try TemporaryFolder()
        #expect(throws: OpenError.missing(name: "nope")) { try ItemOpener.target(for: t.url.appendingPathComponent("nope")) }
    }
}
