import AppKit
import Testing
@testable import FinderpSkin

/// Pop-up windows, held to a recording of Mac OS 9. "." is what shows behind.
@MainActor @Suite struct PopUpSkinTests {
    let skin = PlatinumSkin()
    let charcoal: ResolvedFont

    init() throws {
        charcoal = ResolvedFont(font: try #require(NSFont(name: "Charcoal", size: 12)), family: "Charcoal", requested: "Charcoal", smooth: false)
    }

    func levels(_ c: Canvas, _ y: Int, _ x: Range<Int>) -> String {
        x.map { let p = c.rgb($0, y); return p == [0, 0, 255] ? "." : p[0] == p[1] && p[1] == p[2] ? String(format: "%02X", p[0]) : "??" }.joined(separator: " ")
    }
    func rows(_ c: Canvas, _ y: Range<Int>, _ x: Range<Int>) -> [String] { y.map { levels(c, $0, x) } }
    func canvas(_ size: CGSize, scale: Int = 1, _ draw: () -> Void) -> Canvas {
        Canvas(size, scale: scale) { NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1).setFill(); CGRect(origin: .zero, size: size).fill(); draw() }
    }
    /// A window 160 wide with its tab, 110 wide.
    func window(isOpen: Bool = true, active: Bool = true, scale: Int = 1) -> Canvas {
        canvas(CGSize(width: 164, height: 80), scale: scale) {
            skin.drawPopUp(tab: CGRect(x: 2, y: 0, width: 110, height: 19), body: isOpen ? CGRect(x: 0, y: 19, width: 160, height: 60) : nil, active: active)
        }
    }

    @Test(arguments: [1, 2]) func tabMatchesMacOS9(scale: Int) {
        let c = window(scale: scale)
        #expect(rows(c, 0..<5, 0..<8) == [". . . . 00 00 00 00", ". . . 00 FF FF FF FF", ". . 00 FF FF CC CC CC", ". . 00 FF CC CC CC CC", ". . 00 FF CC CC CC CC"])
        #expect(rows(c, 0..<6, 107..<115) == ["00 00 00 . . . . .", "FF FF FF 00 . . . .", "CC CC CC 99 00 . . .", "CC CC CC 99 00 . . .", "CC CC CC 99 00 44 . .", "CC CC CC 99 00 44 . ."])
        // The line above the window lightens under the tab.
        #expect(rows(c, 18..<25, 0..<7) == [". . 00 FF CC CC CC", "00 00 00 CC 99 99 99", "00 FF FF FF FF FF FF", "00 FF CC CC CC CC CC", "00 FF CC CC CC CC CC", "00 FF AA AA AA AA AA", "00 FF AA 00 00 00 00"])
        #expect(levels(c, 19, 108..<114) == "99 99 99 00 00 00")
    }

    @Test func frameMatchesMacOS9() {
        let c = window()
        #expect(rows(c, 19..<26, 154..<162) == ["00 00 00 00 00 00 . .", "FF FF FF FF CC 00 . .", "CC CC CC CC 99 00 44 .", "CC CC CC CC 99 00 44 .", "AA AA AA CC 99 00 44 .", "00 00 00 EE 99 00 44 .", "CC CC 00 EE 99 00 44 ."])
        #expect(levels(c, 60, 0..<4) == "00 FF AA 00")
        #expect(levels(c, 78, 0..<8) == "00 00 00 00 00 00 00 00")
        #expect(skin.metrics.popUp.border == 4 && skin.metrics.popUp.top == 25 && skin.metrics.popUp.bottom == 1)
    }

    @Test func closedTabIsTheSameTabAlone() {
        let open = window(), closed = window(isOpen: false)
        for y in 0..<19 { #expect(levels(closed, y, 0..<120) == levels(open, y, 0..<120)) }
        #expect(levels(closed, 19, 0..<120).allSatisfy { $0 == "." || $0 == " " })
        #expect(skin.metrics.popUp.tabHeight == 19)
    }

    @Test func titleIsWhereMacOS9PutIt() {
        // One less than the original, whose m was a point wider.
        #expect(skin.popUpTabWidth("Documents", hasIcon: true, font: charcoal) == 109)
        let c = canvas(CGSize(width: 110, height: 19)) {
            NSColor.white.setFill()
            CGRect(x: 0, y: 0, width: 110, height: 19).fill()
            skin.drawPopUpTitle("Documents", icon: NSImage(size: CGSize(width: 16, height: 16)), in: CGRect(x: 0, y: 0, width: 110, height: 19), font: charcoal, active: true, isTarget: false)
        }
        func ink(_ y: Int, _ x: Range<Int>) -> String { x.map { c.rgb($0, y)[0] < 0x50 ? "#" : "." }.joined() }
        // The D and the o.
        #expect((5..<14).map { ink($0, 26..<42) } == [
            ".####...........", ".##.###.........", ".##..##....##...", ".##..##..##..##.", ".##...#..##...#.",
            ".##...#..#....#.", ".##..##..#....#.", ".##..##..##..##.", ".####.....####.."])
        #expect(ink(4, 0..<110).allSatisfy { $0 == "." } && ink(14, 0..<110).allSatisfy { $0 == "." })
    }

    @Test func gripsAndGridMatchMacOS9() {
        let strip = CGRect(x: 0, y: 0, width: 120, height: 21)
        let c = canvas(strip.size) { skin.drawInfoBar(in: strip, active: true, showsGrid: true, isPopUp: true) }
        #expect(rows(c, 2..<5, 0..<16) == [
            "FF DD DD FF DD 77 DD FF DD 77 DD FF DD 55 DD DD", "FF DD FF DD 77 DD FF DD 77 DD FF DD 55 DD DD DD", "FF DD DD 77 DD FF DD 77 DD FF DD 55 DD DD DD DD"])
        #expect(levels(c, 13, 0..<6) == "FF DD 55 DD DD DD")
        #expect(levels(c, 2, 105..<120) == "DD 55 DD FF DD 77 DD FF DD 77 DD FF DD DD AA")
        #expect(levels(c, 13, 114..<120) == "DD DD DD 55 DD AA")
        // The grid mark moves out of the grip's way.
        #expect(levels(c, 3, 20..<37) == "DD DD AA AA AA AA AA AA AA AA AA AA AA AA AA DD DD")
        let off = canvas(strip.size) { skin.drawInfoBar(in: strip, active: false, showsGrid: false, isPopUp: true) }
        #expect(levels(off, 2, 0..<16).allSatisfy { "E ".contains($0) })
    }

    @Test func cornerIsBlank() {
        let r = CGRect(x: 0, y: 0, width: 15, height: 15), c = canvas(r.size) { skin.drawPopUpCorner(in: r, active: true) }
        #expect(rows(c, 0..<3, 0..<15) == [
            "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00", "00 FF FF FF FF FF FF FF FF FF FF FF FF FF CC", "00 FF CC CC CC CC CC CC CC CC CC CC CC CC 99"])
        #expect(levels(c, 14, 0..<15) == "00 CC 99 99 99 99 99 99 99 99 99 99 99 99 99")
    }

    /// System 7 had none, so there is nothing to match, only the skin's own metrics to keep to.
    @Test func systemSevenHasItsOwn() throws {
        let seven = SystemSevenSkin(), m = seven.metrics.popUp
        let chicago = ResolvedFont(font: try #require(NSFont(name: "ChicagoBold", size: 12)), family: "Chicago", requested: "Chicago", smooth: false, greysEdges: false)
        let width = seven.popUpTabWidth("Documents", hasIcon: true, font: chicago)
        let tab = CGRect(x: m.tabInset, y: 0, width: width, height: m.tabHeight), body = CGRect(x: 0, y: m.tabHeight, width: 200, height: 60)
        let c = canvas(CGSize(width: 202, height: 80)) {
            seven.drawPopUp(tab: tab, body: body, active: true)
            seven.drawPopUpTitle("Documents", icon: nil, in: tab, font: chicago, active: true, isTarget: false)
        }
        #expect(c.rgb(0, 40) == [0, 0, 0] && c.rgb(199, 40) == [0, 0, 0] && c.rgb(100, Int(body.maxY) - 1) == [0, 0, 0])
        #expect(c.rgb(1, 40) == [255, 255, 255] && c.rgb(Int(tab.maxX) + 6, 5) == [0, 0, 255])
        #expect(c.rgb(Int(tab.midX), 0) == [0, 0, 0])
    }

    /// While something is dragged over the folder, as in the second recording.
    @Test func theIconDarkensUnderADrag() {
        let icon = NSImage(size: CGSize(width: 16, height: 16), flipped: true) { NSColor(deviceWhite: 0.8, alpha: 1).setFill(); $0.insetBy(dx: 2, dy: 2).fill(); return true }
        let tab = CGRect(x: 0, y: 0, width: 110, height: 19)
        func draw(_ isTarget: Bool) -> Canvas {
            canvas(tab.size) {
                NSColor.white.setFill()
                tab.fill()
                skin.drawPopUpTitle("Documents", icon: icon, in: tab, font: charcoal, active: true, isTarget: isTarget)
            }
        }
        let plain = draw(false), dark = draw(true)
        #expect(plain.rgb(15, 11)[0] == 0xCC && (0x60...0x6C).contains(dark.rgb(15, 11)[0]))
        // Only the icon, not the space around it or the name.
        #expect(dark.rgb(7, 3) == [255, 255, 255] && levels(dark, 9, 24..<110) == levels(plain, 9, 24..<110))
    }

    /// Its tabs have no icon, so the whole tab is chosen as an icon's name would be.
    @Test func systemSevensTabTurnsBlackUnderADrag() throws {
        let seven = SystemSevenSkin(), tab = CGRect(x: 2, y: 0, width: 110, height: seven.metrics.popUp.tabHeight)
        let chicago = ResolvedFont(font: try #require(NSFont(name: "ChicagoBold", size: 12)), family: "Chicago", requested: "Chicago", smooth: false, greysEdges: false)
        let c = canvas(CGSize(width: 120, height: 40)) {
            seven.drawPopUp(tab: tab, body: nil, active: true)
            seven.drawPopUpTitle("Documents", icon: nil, in: tab, font: chicago, active: true, isTarget: true)
        }
        #expect(c.rgb(6, 10) == [0, 0, 0] && c.rgb(108, 10) == [0, 0, 0])
        #expect((14..<100).contains { c.rgb($0, 10) == [255, 255, 255] })
    }
}
