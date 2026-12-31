import Foundation
import Testing
@testable import FinderpCore

@Suite struct FullNameTests {
    @Test func aHiddenExtensionIsInTheFullName() throws {
        let t = try TemporaryFolder()
        var url = try t.file("Letter.txt")
        var values = URLResourceValues()
        values.hasHiddenExtension = true
        try url.setResourceValues(values)
        let item = try FileItem(url: URL(fileURLWithPath: url.path))
        // macOS shows the extension anyway if Finder is set to show them all.
        #expect(item.name == "Letter" || item.name == "Letter.txt")
        #expect(item.fullName == "Letter.txt")
    }
    @Test func theExtensionIsNotAddedTwice() {
        #expect(item("/x/Letter.txt", "Letter.txt").fullName == "Letter.txt")
        #expect(item("/x/Letter.TXT", "Letter.TXT").fullName == "Letter.TXT")
        #expect(item("/x/README", "README").fullName == "README")
    }
    @Test func applicationsKeepTheirTranslatedNames() {
        #expect(item("/x/Calendar.app", "Kalender", .application).fullName == "Kalender.app")
    }
    @Test func foldersAndDisksKeepTheirNames() {
        #expect(item("/x/Photos.localized", "Fotos", .folder).fullName == "Fotos")
    }

    private func item(_ path: String, _ name: String, _ kind: ItemKind = .document) -> FileItem {
        FileItem(url: URL(fileURLWithPath: path), name: name, kind: kind, kindDescription: "")
    }
}
