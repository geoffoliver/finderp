import Foundation
import Testing
@testable import FinderpCore

@Suite struct TypedPathTests {
    @Test func foldersOpen() async throws {
        let t = try TemporaryFolder(), folder = try t.folder("Some Folder")
        #expect(try await TypedPath.resolve("  \(folder.path)/ ", from: t.url) == .folder(folder.standardizedFileURL))
        #expect(try await TypedPath.resolve("Some Folder/../Some Folder", from: t.url) == .folder(folder.standardizedFileURL))
    }

    @Test func tildeMeansHome() async throws {
        let home = URL.homeDirectory.standardizedFileURL.path
        for typed in ["~", "~/"] {
            guard case .folder(let url) = try await TypedPath.resolve(typed, from: URL(fileURLWithPath: "/")) else { Issue.record("not a folder"); continue }
            #expect(url.path == home)
        }
    }

    @Test func filesPackagesAndBrokenAliasesAreShownNotOpened() async throws {
        let t = try TemporaryFolder(), file = try t.file("a.txt"), app = try t.folder("Thing.app")
        let broken = try t.symlink("broken", to: "/nonexistent/finderp")
        for url in [file, app, broken] {
            guard case .item(let found) = try await TypedPath.resolve(url.path, from: t.url) else { Issue.record("opened \(url)"); continue }
            #expect(found.path == url.path)
        }
    }

    @Test func nothingThereIsAnError() async throws {
        let t = try TemporaryFolder()
        await #expect(throws: TypedPath.Problem.nothingThere("/nonexistent/finderp")) { try await TypedPath.resolve("/nonexistent/finderp", from: t.url) }
        await #expect(throws: TypedPath.Problem.empty) { try await TypedPath.resolve("  ", from: t.url) }
    }
}
