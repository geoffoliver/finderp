import Foundation
import Synchronization
import Testing
@testable import FinderpCore

@Suite struct NameQueryTests {
    func matches(_ typed: String, _ name: String) -> Bool { NameQuery(typed)?.matches(name) ?? false }

    @Test func anyPartOfTheNameWillDo() {
        #expect(matches("port", "Report.pdf") && matches(".PDF", "Report.pdf") && matches("resume", "Résumé") && matches("résumé", "RESUME"))
        #expect(!matches("reports", "Report.pdf"))
    }
    @Test func everyWordMustBeThereInAnyOrder() {
        #expect(matches(" 2026  tax ", "Tax return 2026.pdf") && !matches("tax 2025", "Tax return 2026.pdf"))
    }
    @Test func aTypedSlashIsAColonOnDisk() { #expect(matches("and/or", "and:or.txt")) }
    @Test func nothingTypedIsNoQuery() { #expect(NameQuery("") == nil && NameQuery(" \n") == nil) }
    @Test func spotlightIsNotGivenPatterns() {
        #expect(NameQuery(#"a* "b\"#)?.spotlight == #"kMDItemFSName == "*a\**"cd && kMDItemFSName == "*\"b\\*"cd"#)
    }
}

@Suite struct FileSearcherTests {
    /// Never asks the real Spotlight.
    func searcher(spotlight: [String] = [], mounts: [MountedDisks.Mount] = []) -> FileSearcher {
        var s = FileSearcher()
        s.spotlight = { _, _, _ in spotlight }
        s.mounts = { mounts }
        return s
    }
    func found(_ typed: String, in folder: URL, hidden: Bool = false, _ searcher: FileSearcher) async throws -> [String] {
        var paths: [String] = []
        for try await news in searcher.search(for: NameQuery(typed)!, in: folder, showHidden: hidden) {
            if case .found(let items) = news { paths += items.map(\.url.standardizedFileURL.path) }
        }
        #expect(paths.allSatisfy { $0.hasPrefix(folder.path + "/") })
        return paths.map { String($0.dropFirst(folder.path.count + 1)) }.sorted()
    }

    @Test func looksInFoldersAtAnyDepth() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b/note things"); try t.file("a/b/Note.txt"); try t.file("note"); try t.file("other")
        #expect(try await found("note", in: t.url, searcher()) == ["a/b/Note.txt", "a/b/note things", "note"])
    }

    @Test func packagesAreFoundButNotLookedIn() async throws {
        let t = try TemporaryFolder()
        try t.folder("note.app/Contents"); try t.file("note.app/Contents/note.txt"); try t.folder("v1.note"); try t.file("v1.note/note")
        #expect(try await found("note", in: t.url, searcher()) == ["note.app", "v1.note", "v1.note/note"])
    }

    @Test func hiddenItemsAreLeftOutUnlessTheyAreShown() async throws {
        let t = try TemporaryFolder()
        try t.file(".note"); try t.folder(".secret"); try t.file(".secret/note"); var flagged = try t.folder("flagged"); try t.file("flagged/note")
        var values = URLResourceValues()
        values.isHidden = true
        try flagged.setResourceValues(values)
        #expect(try await found("note", in: t.url, searcher()) == [])
        #expect(try await found("note", in: t.url, hidden: true, searcher()) == [".note", ".secret/note", "flagged/note"])
        // Unless that is where the search was asked for.
        #expect(try await found("note", in: flagged, searcher()) == ["note"])
    }

    @Test func linksAreFoundButNotFollowed() async throws {
        let t = try TemporaryFolder()
        try t.folder("a"); try t.file("a/note"); try t.symlink("note link", to: "a"); try t.symlink("a/loop", to: "..")
        #expect(try await found("note", in: t.url, searcher()) == ["a/note", "note link"])
    }

    @Test func otherDisksInsideAreNotTouched() async throws {
        let t = try TemporaryFolder()
        try t.folder("note share"); try t.file("note share/note"); try t.file("note")
        let real = try #require(realpath(t.url.path, nil))
        defer { free(real) }
        let server = MountedDisks.Mount(path: String(cString: real) + "/note share", source: "//nas/x", isLocal: false, isShown: true)
        #expect(try await found("note", in: t.url, searcher(mounts: [server])) == ["note"])
        #expect(try await found("note", in: t.url, searcher(spotlight: [t.url.path + "/note share/note"], mounts: [server])) == ["note"])
    }

    @Test func theComputerIsEveryLocalDisk() async throws {
        let t = try TemporaryFolder()
        for name in ["one", "two", "nas"] { try t.folder(name); try t.file("\(name)/note") }
        let s = searcher(mounts: ["one", "two", "nas"].map { .init(path: t.url.path + "/" + $0, source: "x", isLocal: $0 != "nas", isShown: true) })
        #expect(s.places(for: FolderPath.computer) == [t.url.path + "/one", t.url.path + "/two"])
    }

    @Test func spotlightAnswersFirstUnderTheSameRules() async throws {
        let t = try TemporaryFolder()
        try t.folder("a/b"); try t.file("a/b/note"); try t.folder("x.app"); try t.file("x.app/note"); try t.folder(".h"); try t.file(".h/note"); try t.file("other")
        let walk = DispatchSemaphore(value: 0)
        var s = searcher(spotlight: ["a/b/note", "x.app/note", ".h/note", "gone note", "other"].map { t.url.path + "/" + $0 } + ["/etc/note"])
        s.willRead = { _ in walk.wait() }
        defer { for _ in 0..<20 { walk.signal() } }
        var names: [String] = []
        for try await news in s.search(for: NameQuery("note")!, in: t.url) {
            if case .found(let items) = news { names = items.map(\.url.path); break }
        }
        #expect(names == [t.url.path + "/a/b/note"])
    }

    @Test func aServerIsNotSearchedWithSpotlight() async throws {
        let t = try TemporaryFolder(), asked = Mutex(false)
        try t.file("note")
        var s = searcher(mounts: [.init(path: t.url.path, source: "//nas/x", isLocal: false, isShown: true)])
        s.spotlight = { _, _, _ in asked.withLock { $0 = true }; return [] }
        #expect(try await found("note", in: t.url, s) == ["note"])
        #expect(!asked.withLock { $0 })
    }

    @Test func foldersThatMayNotBeReadAreMentioned() async throws {
        let t = try TemporaryFolder(), locked = try t.folder("locked")
        try t.file("note")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        var skipped = 0, count = 0
        for try await news in searcher().search(for: NameQuery("note")!, in: t.url) {
            switch news { case .found(let items): count += items.count; case .skippedFolder: skipped += 1 }
        }
        #expect(skipped == 1 && count == 1)
        await #expect(throws: (any Error).self) { try await found("note", in: locked, searcher()) }
        await #expect(throws: (any Error).self) { try await found("note", in: t.url.appendingPathComponent("gone"), searcher()) }
    }

    @Test func applicationsIncludeThoseOfTheSystem() async throws {
        var names: [String] = []
        for try await news in searcher().search(for: NameQuery("TextEdit")!, in: URL(fileURLWithPath: "/Applications")) {
            if case .found(let items) = news { names += items.map(\.url.path) }
        }
        #expect(names.contains("/System/Applications/TextEdit.app"))
        #expect(DirectoryLoader.shownFolder(for: URL(fileURLWithPath: "/System/Applications/Utilities")).path == "/Applications/Utilities")
        #expect(DirectoryLoader.shownFolder(for: URL(fileURLWithPath: "/tmp")).path == "/tmp")
    }
}

@MainActor @Suite struct FolderSearchTests {
    let t: TemporaryFolder
    init() throws { t = try TemporaryFolder() }

    private func search(limit: Int = 100, _ change: (inout FileSearcher) -> Void = { _ in }) -> FolderSearch {
        var s = FileSearcher()
        s.spotlight = { _, _, _ in [] }
        change(&s)
        return FolderSearch(searcher: s, limit: limit)
    }
    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record(what)
    }
    private func names(_ s: FolderSearch) -> [String] { s.items.map(\.url.lastPathComponent) }

    @Test func resultsAreSortedAndListedOnce() async throws {
        for name in ["note 10", "note 2", "note 1"] { try t.file(name, bytes: name.count) }
        let all = ["note 10", "note 2"].map { t.url.path + "/" + $0 }
        let s = search { $0.spotlight = { _, _, _ in all } }
        s.start(NameQuery("note")!, in: t.url)
        #expect(s.phase == .looking)
        try await wait("never finished") { s.phase == .finished }
        #expect(names(s) == ["note 1", "note 2", "note 10"])
        s.sortOrder = FolderSort(key: .name, ascending: false)
        try await wait("never sorted") { self.names(s) == ["note 10", "note 2", "note 1"] }
        #expect(s.phase == .finished)
    }

    @Test func stoppingIsImmediateAndKeepsWhatWasFound() async throws {
        try t.file("note"); try t.folder("deep"); try t.file("deep/note 2")
        let hold = DispatchSemaphore(value: 0)
        defer { hold.signal() }
        // As a server that stops answering would.
        let s = search { $0.willRead = { if $0.hasSuffix("/deep") { hold.wait() } } }
        s.start(NameQuery("note")!, in: t.url)
        try await wait("nothing shown") { self.names(s) == ["note"] }
        #expect(s.phase == .looking)
        s.stop()
        #expect(s.phase == .stopped && names(s) == ["note"])
    }

    @Test func aNewSearchReplacesTheLast() async throws {
        try t.file("note"); try t.file("other")
        let s = search()
        s.start(NameQuery("note")!, in: t.url)
        s.start(NameQuery("other")!, in: t.url)
        #expect(s.items.isEmpty)
        try await wait("never finished") { s.phase == .finished }
        #expect(names(s) == ["other"])
    }

    @Test func thereIsALimit() async throws {
        for i in 0..<30 { try t.file("note \(i)") }
        let s = search(limit: 10)
        s.start(NameQuery("note")!, in: t.url)
        try await wait("never full") { s.phase == .full }
        #expect(s.items.count == 10)
    }

    @Test func aMissingFolderIsExplained() async throws {
        let s = search()
        s.start(NameQuery("note")!, in: t.url.appendingPathComponent("gone"))
        try await wait("never failed") { if case .failed(let why) = s.phase { why.contains("gone") } else { false } }
    }

    @Test func resultsFollowChangesToFiles() async throws {
        let one = try t.file("note 1"); try t.folder("a"); try t.file("a/note 2"); let three = try t.file("note 3")
        let s = search()
        s.start(NameQuery("note")!, in: t.url)
        try await wait("never finished") { s.phase == .finished }
        let a = t.url.appendingPathComponent("a"), b = t.url.appendingPathComponent("b"), new = t.url.appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: a, to: b)
        try FileManager.default.moveItem(at: one, to: new)
        try FileManager.default.removeItem(at: three)
        s.relocate(a, to: b)
        s.relocate(one, to: new)
        s.relocate(three, to: nil)
        try await wait("never followed") { s.items.map(\.url.path) == [b.path + "/note 2", new.path] }
    }
}
