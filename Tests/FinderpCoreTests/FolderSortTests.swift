import Foundation
import Testing
@testable import FinderpCore

@Suite struct FolderSortTests {
    func item(_ name: String, size: Int64? = nil, kind: String = "Document", created: Double? = nil, modified: Double? = nil) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/x/\(name)"), name: name, kind: .document, kindDescription: kind,
                 size: size, created: created.map(Date.init(timeIntervalSince1970:)), modified: modified.map(Date.init(timeIntervalSince1970:)))
    }
    func sorted(_ key: SortKey, ascending: Bool = true, _ items: [FileItem]) -> [String] {
        FolderSort(key: key, ascending: ascending).sorted(items).map(\.name)
    }

    @Test func namesSortNaturally() {
        let items = ["File 10", "file 2", "File 1", "apple"].map { item($0) }
        #expect(sorted(.name, items) == ["apple", "File 1", "file 2", "File 10"])
        #expect(sorted(.name, ascending: false, items) == ["File 10", "file 2", "File 1", "apple"])
    }
    @Test func unknownSizesComeFirst() {
        #expect(sorted(.size, [item("big", size: 9), item("folder"), item("empty", size: 0)]) == ["folder", "empty", "big"])
    }
    @Test func datesSort() {
        let items = [item("new", modified: 20), item("old", modified: 10)]
        #expect(sorted(.modified, items) == ["old", "new"])
        #expect(sorted(.modified, ascending: false, items) == ["new", "old"])
    }
    @Test func datesCreatedSortApartFromDatesModified() {
        let items = [item("new", created: 20, modified: 30), item("old", created: 10, modified: 40), item("unknown", modified: 50)]
        #expect(sorted(.created, items) == ["unknown", "old", "new"])
        #expect(sorted(.created, ascending: false, items) == ["new", "old", "unknown"])
    }
    @Test func tiesFallBackToNameInBothDirections() {
        let items = [item("b", kind: "Text"), item("a", kind: "Text"), item("c", kind: "Image")]
        #expect(sorted(.kind, items) == ["c", "a", "b"])
        #expect(sorted(.kind, ascending: false, items) == ["a", "b", "c"])
    }
}
