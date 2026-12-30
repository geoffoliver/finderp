import Foundation
import Testing
@testable import FinderpCore

@Suite struct FileNamesTests {
    func names(_ style: FileNames.Style, _ name: String, isFolder: Bool = false, _ count: Int = 3) -> [String] {
        Array(FileNames.candidates(style, for: name, isFolder: isFolder).prefix(count))
    }

    @Test func copiesKeepTheExtension() {
        #expect(names(.copy, "Notes.txt") == ["Notes copy.txt", "Notes copy 2.txt", "Notes copy 3.txt"])
    }
    @Test func copyingACopyCountsUp() {
        #expect(names(.copy, "Notes copy.txt", 2) == ["Notes copy 2.txt", "Notes copy 3.txt"])
        #expect(names(.copy, "Notes copy 7.txt", 1) == ["Notes copy 8.txt"])
    }
    @Test func hugeNumbersDoNotOverflow() {
        #expect(names(.copy, "a copy \(Int.max)", 1) == ["a copy \(Int.max) copy"])
    }
    @Test func folderNamesHaveNoExtension() {
        #expect(names(.copy, "Version 1.2", isFolder: true, 1) == ["Version 1.2 copy"])
    }
    @Test func hiddenFilesHaveNoExtension() {
        #expect(names(.copy, ".profile", 1) == [".profile copy"])
    }
    @Test func aliasesAndNewFolders() {
        #expect(names(.alias, "Notes.txt", 2) == ["Notes.txt alias", "Notes.txt alias 2"])
        #expect(names(.plain, "untitled folder", isFolder: true, 2) == ["untitled folder", "untitled folder 2"])
    }
    @Test func longNamesAreShortenedToFit() {
        let name = names(.copy, String(repeating: "é", count: 125) + ".txt", 1)[0]
        #expect(name.utf8.count <= 255)
        #expect(name.hasSuffix("é copy.txt"))
    }

    @Test func typedNames() throws {
        #expect(try FileNames.stored("a/b", replacing: "x") == "a:b")
        #expect(try FileNames.stored(".profile2", replacing: ".profile") == ".profile2")
        for bad in ["", "a:b", ".", "..", ".hidden", String(repeating: "a", count: 256)] {
            #expect(throws: FileOperationError.self, "\(bad)") { try FileNames.stored(bad, replacing: "x") }
        }
    }
}
