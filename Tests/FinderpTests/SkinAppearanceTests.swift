import AppKit
import Testing
@testable import Finderp
import FinderpSkin

@MainActor @Suite struct SkinAppearanceTests {
    @Test func fontChoicesAreSavedAndCanGoBackToTheDefault() {
        let defaults = UserDefaults(suiteName: "FinderpTests-\(UUID())")!
        let a = SkinAppearance(defaults: defaults)
        #expect(a.choice(for: .views) == nil)
        a.setChoice(FontChoice(family: "Monaco", size: 14, smooth: false), for: .views)
        #expect(a.font(.views).family == "Monaco")
        let reread = SkinAppearance(defaults: defaults)
        #expect(reread.font(.views).font.pointSize == 14)
        #expect(!reread.font(.views).smooth)
        #expect(reread.choice(for: .system) == nil)
        reread.setChoice(nil, for: .views)
        #expect(reread.font(.views).family == "Geneva")
    }
}
