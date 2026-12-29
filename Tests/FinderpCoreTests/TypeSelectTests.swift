import Foundation
import Testing
@testable import FinderpCore

@Suite struct TypeSelectTests {
    let names = ["Apple", "Banana", "Bandana", "Éclair", "Fig"]

    @Test func typingNarrowsTheMatch() {
        var t = TypeSelect()
        #expect(t.type("b", at: 0, names: names) == 1)
        #expect(t.type("a", at: 0.1, names: names) == 1)
        #expect(t.type("n", at: 0.2, names: names) == 1)
        #expect(t.type("d", at: 0.3, names: names) == 2)
    }
    @Test func pausingStartsOver() {
        var t = TypeSelect()
        _ = t.type("b", at: 0, names: names)
        #expect(t.type("f", at: 5, names: names) == 4)
    }
    @Test func accentsAndCaseAreIgnored() {
        var t = TypeSelect()
        #expect(t.type("e", at: 0, names: names) == 3)
    }
    @Test func noMatchPicksTheNextNameAlphabetically() {
        var t = TypeSelect()
        #expect(t.type("c", at: 0, names: names) == 3)
        var u = TypeSelect()
        #expect(u.type("z", at: 0, names: names) == 4)
        var v = TypeSelect()
        #expect(v.type("z", at: 0, names: []) == nil)
    }
}
