import AppKit
import Testing
@testable import FinderpSkin

@MainActor @Suite struct FontResolverTests {
    let defaults = SkinFonts(system: FontChoice(family: "Charcoal", size: 12), views: FontChoice(family: "Geneva", size: 10))

    func resolver(installed: Set<String>) -> FontResolver {
        FontResolver { family, size in installed.contains(family) ? NSFont(name: "Courier", size: size) : nil }
    }

    @Test func chosenFontWins() {
        let r = resolver(installed: ["Monaco", "Charcoal"]).resolve(.system, choice: FontChoice(family: "Monaco", size: 14), defaults: defaults)
        #expect(r.family == "Monaco")
        #expect(r.font.pointSize == 14)
        #expect(!r.isFallback)
    }
    @Test func systemRoleFallsBackInOrder() {
        let missing = FontChoice(family: "Gone", size: 12)
        #expect(resolver(installed: ["Charcoal", "Chicago"]).resolve(.system, choice: missing, defaults: defaults).family == "Charcoal")
        let chicago = resolver(installed: ["Chicago"]).resolve(.system, choice: missing, defaults: defaults)
        #expect(chicago.family == "Chicago")
        #expect(chicago.isFallback)
        #expect(chicago.requested == "Gone")
    }
    @Test func viewsRoleFallsBackToGeneva() {
        let r = resolver(installed: ["Geneva", "Chicago"]).resolve(.views, choice: FontChoice(family: "Gone", size: 9), defaults: defaults)
        #expect(r.family == "Geneva")
    }
    @Test func noFontsAtAllStillGivesAFont() {
        for role in FontRole.allCases {
            let r = resolver(installed: []).resolve(role, choice: nil, defaults: defaults)
            #expect(r.isFallback)
            #expect(r.font.pointSize > 0)
        }
    }
    @Test func installedFamiliesAreFoundForReal() {
        #expect(FontResolver.installed.resolve(.views, choice: nil, defaults: defaults).font.familyName == "Geneva")
        #expect(FontResolver.installed.resolve(.views, choice: FontChoice(family: "No Such Font", size: 10), defaults: defaults).isFallback)
    }
}
