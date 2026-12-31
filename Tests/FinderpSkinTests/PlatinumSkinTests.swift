import AppKit
import Testing
@testable import FinderpSkin

/// Draws into a bitmap at a given scale and reads pixels back, top left first.
@MainActor struct Canvas {
    let rep: NSBitmapImageRep
    let scale: Int

    init(_ size: CGSize, scale: Int, draw: () -> Void) {
        self.scale = scale
        rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        context.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Red, green and blue at a point, sampled in its last device pixel.
    func rgb(_ x: Int, _ y: Int) -> [Int] {
        var p = [Int](repeating: 0, count: 4)
        rep.getPixel(&p, atX: x * scale + scale - 1, y: y * scale + scale - 1)
        return Array(p.prefix(3))
    }
}

@MainActor @Suite struct PlatinumSkinTests {
    let skin = PlatinumSkin()
    let black = [0, 0, 0], white = [255, 255, 255]
    let size = CGSize(width: 200, height: 120)

    let font = ResolvedFont(font: NSFont(name: "Geneva", size: 10)!, family: "Geneva", requested: "Geneva", smooth: false)

    /// Grey levels along a row, written as they were read from Mac OS 9.
    func row(_ c: Canvas, _ y: Int, _ x: Range<Int>) -> String { x.map { hex(c.rgb($0, y)) }.joined(separator: " ") }
    func column(_ c: Canvas, _ x: Int, _ y: Range<Int>) -> String { y.map { hex(c.rgb(x, $0)) }.joined(separator: " ") }
    func hex(_ p: [Int]) -> String {
        p[0] == p[1] && p[1] == p[2] ? String(format: "%02X", p[0]) : p.map { String(format: "%02X", $0) }.joined()
    }

    /// A window with its shadow, 200 by 120, on a mid blue background.
    func frame(active: Bool, scale: Int, grow: Bool = false) -> Canvas {
        Canvas(CGSize(width: 201, height: 121), scale: scale) {
            NSColor.systemTeal.setFill()
            CGRect(x: 0, y: 0, width: 201, height: 121).fill()
            skin.drawFrame(CGRect(origin: .zero, size: size), active: active)
            if grow { skin.drawGrowBox(in: CGRect(x: 179, y: 99, width: 19, height: 19), active: active) }
        }
    }

    @Test(arguments: [1, 2]) func frameMatchesMacOS9(scale: Int) {
        let c = frame(active: true, scale: scale)
        #expect(row(c, 60, 0..<6) == "00 FF CC CC 99 00")
        #expect(row(c, 60, 194..<201) == "00 FF CC CC 99 00 00")
        #expect(row(c, 1, 197..<200) == "FF CC 00")
        #expect(column(c, 60, 0..<3) == "00 FF CC")
        #expect(column(c, 60, 19..<22) == "CC 99 00")
        #expect(column(c, 60, 114..<121) == "00 FF CC CC 99 00 00")
        #expect(row(c, 118, 0..<3) == "00 CC 99")
    }
    @Test(arguments: [1, 2]) func inactiveFrameIsFlat(scale: Int) {
        let c = frame(active: false, scale: scale, grow: true)
        #expect(row(c, 60, 0..<6) == "55 DD DD DD DD 55")
        #expect(row(c, 60, 194..<201) == "55 DD DD DD DD 55 55")
        #expect(column(c, 60, 19..<22) == "DD DD 55")
        #expect(row(c, 108, 179..<199) == "55 " + Array(repeating: "DD", count: 19).joined(separator: " "))
    }
    @Test func growBoxMatchesMacOS9() {
        let c = frame(active: true, scale: 1, grow: true)
        #expect(row(c, 99, 194..<198) == "00 FF CC CC")
        #expect(row(c, 107, 179..<198) == "00 FF CC CC CC FF CC 77 CC FF CC 77 CC FF FF CC CC CC CC")
        #expect(row(c, 114, 179..<182) == "00 FF CC")
        #expect(row(c, 115, 179..<182) == "FF FF CC")
    }
    @Test(arguments: [1, 2]) func boxesMatchMacOS9(scale: Int) {
        func draw(_ kind: TitleBarBox) -> Canvas {
            let s = CGSize(width: 13, height: 13)
            return Canvas(s, scale: scale) { skin.drawBox(kind, in: CGRect(origin: .zero, size: s), pressed: false) }
        }
        let close = draw(.close), zoom = draw(.zoom), collapse = draw(.collapse)
        #expect(row(close, 0, 0..<13) == "88 88 88 88 88 88 88 88 88 88 88 88 CC")
        #expect(row(close, 2, 0..<13) == "88 22 FF CC CC CC CC CC CC CC CC 22 FF")
        #expect(row(close, 3, 0..<13) == "88 22 CC 99 99 AA AA BB BB CC 88 22 FF")
        #expect(row(close, 9, 0..<13) == "88 22 CC CC CC DD DD EE EE FF 88 22 FF")
        #expect(row(close, 10, 0..<13) == "88 22 CC 88 88 88 88 88 88 88 88 22 FF")
        #expect(row(close, 12, 0..<13) == "CC FF FF FF FF FF FF FF FF FF FF FF FF")
        #expect(row(zoom, 3, 0..<13) == "88 22 CC 99 99 AA AA 22 BB CC 88 22 FF")
        #expect(row(zoom, 7, 0..<13) == "88 22 22 22 22 22 22 22 DD EE 88 22 FF")
        #expect(row(collapse, 5, 0..<13) == "88 22 22 22 22 22 22 22 22 22 22 22 FF")
        #expect(row(collapse, 6, 0..<13) == "88 22 CC AA BB BB CC CC DD DD 88 22 FF")
    }
    @Test func pressedBoxesLookDifferent() {
        func pixels(_ kind: TitleBarBox, _ pressed: Bool) -> Data {
            let s = CGSize(width: 13, height: 13)
            return Canvas(s, scale: 1) { skin.drawBox(kind, in: CGRect(origin: .zero, size: s), pressed: pressed) }.rep.tiffRepresentation!
        }
        for kind in TitleBarBox.allCases { #expect(pixels(kind, false) != pixels(kind, true)) }
    }
    @Test func onlyActiveTitleBarsHaveRidges() {
        let bar = CGRect(x: 0, y: 0, width: 200, height: 22)
        func draw(_ active: Bool) -> Canvas {
            Canvas(bar.size, scale: 1) {
                NSColor(hex: 0xCCCCCC).setFill()
                bar.fill()
                skin.drawTitle("Hi", icon: nil, in: bar, ridges: 21...163, font: font, active: active)
            }
        }
        #expect(column(draw(true), 30, 3..<17) == "CC FF 77 FF 77 FF 77 FF 77 FF 77 FF 77 CC")
        #expect(row(draw(true), 5, 20..<23) == "CC CC 77")
        #expect(row(draw(true), 4, 160..<164) == "FF FF CC CC")
        #expect(Set(column(draw(false), 30, 3..<17).split(separator: " ")) == ["CC"])
    }
    @Test func infoBarMatchesMacOS9() {
        let bar = CGRect(x: 0, y: 0, width: 100, height: skin.metrics.infoBarHeight)
        let on = Canvas(bar.size, scale: 1) { skin.drawInfoBar(in: bar, active: true, showsGrid: true, isPopUp: false) }
        let off = Canvas(bar.size, scale: 1) { skin.drawInfoBar(in: bar, active: false, showsGrid: true, isPopUp: false) }
        #expect(row(on, 0, 97..<100) == "FF FF DD")
        #expect(row(on, 4, 0..<10) == "FF DD DD DD AA DD DD DD AA DD")
        #expect(column(on, 50, 17..<21) == "DD DD AA 00")
        #expect(row(off, 4, 0..<10) == "EE EE EE EE AA EE EE EE AA EE")
        #expect(column(off, 50, 17..<21) == "EE EE EE 55")
    }
    @Test func verticalScrollerMatchesMacOS9() {
        let bar = CGRect(x: 0, y: 0, width: 15, height: 100)
        let c = Canvas(bar.size, scale: 1) { skin.drawScroller(ScrollerState(knob: 0..<30), in: bar, vertical: true, active: true) }
        #expect(row(c, 0, 0..<15) == "00 EE" + String(repeating: " CCCCFF", count: 12) + " 9999FF")
        #expect(row(c, 5, 0..<3) == "00 CCCCFF 9999FF")
        #expect(row(c, 11, 0..<15) == "00 CCCCFF 9999FF 9999FF EE" + String(repeating: " CCCCFF", count: 6) + " 9999FF 9999FF 9999FF 6666CC")
        #expect(row(c, 12, 3..<13) == "9999FF 9999FF" + String(repeating: " 333399", count: 7) + " 9999FF")
        #expect(column(c, 7, 29..<34) == "6666CC 00 77 88 AA")
        #expect(row(c, 40, 0..<15) == "00 77 88 AA AA AA AA AA AA AA AA AA AA BB CC")
        // Both arrows are at the bottom.
        #expect(row(c, 70, 0..<15) == Array(repeating: "00", count: 15).joined(separator: " "))
        #expect(row(c, 76, 0..<15) == "00 FF DD DD DD DD DD 00 00 DD DD DD DD DD BB")
        #expect(row(c, 79, 0..<15) == "00 FF DD DD 00 00 00 00 00 00 00 00 DD DD BB")
        #expect(row(c, 91, 0..<15) == "00 FF DD DD 00 00 00 00 00 00 00 00 DD DD BB")
        #expect(row(c, 99, 0..<15) == "00 DD BB BB BB BB BB BB BB BB BB BB BB BB BB")
    }
    @Test func scrollersWithNothingToScrollAreFlat() {
        let bar = CGRect(x: 0, y: 0, width: 100, height: 15)
        func draw(_ active: Bool) -> Canvas {
            Canvas(bar.size, scale: 1) { skin.drawScroller(ScrollerState(knob: nil), in: bar, vertical: false, active: active) }
        }
        #expect(row(draw(true), 7, 68..<100) == "EE EE 55 EE EE EE EE EE 88 88 88 88 EE EE EE EE EE 88 EE EE EE EE EE 88 88 88 88 EE EE EE EE EE")
        #expect(column(draw(true), 30, 0..<3) == "00 EE EE")
        #expect(Set(row(draw(false), 7, 0..<100).split(separator: " ")) == ["EE"])
        #expect(column(draw(false), 30, 0..<3) == "55 EE EE")
    }
    /// The label under a folder on a Mac OS 9 screen.
    @Test func namesMatchMacOS9() {
        let real = """
            .....................................................
            .....................................................
            .###........................................#........
            .#..#.......................................#........
            .#...#..##...##...#..#..###.##...##...###..###..##...
            .#...#.#..#.#..#..#..#..#..#..#.#..#..#..#..#..#..#..
            .#...#.#..#.#.....#..#..#..#..#.####..#..#..#...##...
            .#...#.#..#.#.....#..#..#..#..#.#.....#..#..#.....#..
            .#..#..#..#.#..#..#..#..#..#..#.#..#..#..#..#..#..#..
            .###....##...##....###..#..#..#..##...#..#...#..##...
            .....................................................
            .....................................................
            .....................................................
            """
        let area = CGRect(x: 0, y: 0, width: 53, height: 13)
        let c = Canvas(area.size, scale: 1) {
            NSColor.white.setFill()
            area.fill()
            SkinText.drawLine(SkinText.attributed("Documents", font: font, color: .black), in: area, font: font)
        }
        let ours = (0..<13).map { y in (0..<53).map { c.rgb($0, y) == black ? "#" : "." }.joined() }.joined(separator: "\n")
        #expect(ours == real)
    }
    @Test func pixelTextIsCrispAtEveryScale() {
        let area = CGRect(x: 0, y: 0, width: 80, height: 13)
        func draw(_ scale: Int) -> Canvas {
            Canvas(area.size, scale: scale) {
                NSColor.white.setFill()
                area.fill()
                SkinText.drawLine(SkinText.attributed("Documents", font: font, color: .black), in: area, font: font)
            }
        }
        let one = draw(1), two = draw(2)
        for y in 0..<13 {
            #expect(Set(row(one, y, 0..<80).split(separator: " ")).isSubset(of: ["00", "FF"]))
            #expect(row(one, y, 0..<80) == row(two, y, 0..<80))
        }
    }
    @Test func emojiAndLongNamesStillDraw() {
        #expect(SkinText.width(SkinText.attributed("🎉", font: font, color: .black), font: font) > 0)
        let short = PixelText.shortened("A document with quite a long name.rtf", font.font, to: 100)
        #expect(short.contains("…") && short.hasPrefix("A doc") && short.hasSuffix(".rtf"))
        #expect(PixelText.width(short, font.font)! <= 100)
    }
    /// With tightening on, macOS draws Geneva's letters on top of each other.
    @Test func longNamesAreShortenedWithoutSquashingLetters() throws {
        let font = FontResolver.installed.resolve(.views, choice: nil, defaults: skin.defaultFonts)
        let text = SkinText.attributed("A long name", font: font, color: .black)
        let style = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(!style.allowsDefaultTighteningForTruncation)
    }
    @Test func aliasBadgeSitsAtTheBottomLeft() {
        let s = CGSize(width: 32, height: 32)
        let c = Canvas(s, scale: 1) { skin.drawAliasBadge(in: CGRect(origin: .zero, size: s)) }
        #expect(c.rep.colorAt(x: 6, y: 26)!.alphaComponent == 1)
        #expect(c.rep.colorAt(x: 28, y: 3)!.alphaComponent == 0)
    }
    @Test func folderIconIsVisibleAndCentred() {
        let c = Canvas(CGSize(width: 32, height: 32), scale: 1) { skin.drawFolderIcon(in: CGRect(x: 0, y: 0, width: 32, height: 32)) }
        #expect(c.rep.colorAt(x: 12, y: 18)!.alphaComponent == 1)
        #expect(c.rep.colorAt(x: 0, y: 0)!.alphaComponent == 0)
    }
    @Test(arguments: [16, 32]) func trashIconIsATallCan(size: Int) {
        let c = Canvas(CGSize(width: size, height: size), scale: 1) { skin.drawTrashIcon(in: CGRect(x: 0, y: 0, width: size, height: size), isFull: false) }
        func alpha(_ x: Int, _ y: Int) -> CGFloat { c.rep.colorAt(x: x, y: y)!.alphaComponent }
        #expect(alpha(size / 2, size / 2) == 1)
        for corner in [0, size - 1] { #expect(alpha(corner, size - 1) == 0 && alpha(corner, 0) == 0 && alpha(corner, size / 2) == 0) }
        #expect(alpha(size / 2, size - size / 16 - 1) == 1)
    }
    // MARK: Lists

    /// The first and last black pixel across a drawing, below its top line.
    func ink(_ c: Canvas, _ x: Range<Int>, _ y: Range<Int>) -> ClosedRange<Int>? {
        let marked = x.filter { x in y.contains { c.rgb(x, $0) == black } }
        return marked.first.map { $0...marked.last! }
    }
    @Test func headingsMatchMacOS9() {
        func draw(_ title: String, _ width: CGFloat, sorted: Bool = false, right: Bool = false, indent: CGFloat = 7) -> Canvas {
            let r = CGRect(x: 0, y: 0, width: width, height: skin.metrics.headerHeight)
            return Canvas(r.size, scale: 1) { skin.drawHeading(title, in: r, sorted: sorted, alignment: right ? .right : .left, indent: indent, font: font) }
        }
        let name = draw("Name", 214, sorted: true, indent: 43), size = draw("Size", 66, right: true), date = draw("Date Modified", 178)
        #expect(column(name, 20, 0..<21) == "11 55 " + Array(repeating: "88", count: 17).joined(separator: " ") + " AA 44")
        #expect(column(date, 170, 0..<21) == "66 FF " + Array(repeating: "CC", count: 17).joined(separator: " ") + " 88 33")
        #expect(row(name, 10, 0..<4) == "11 55 88 88" && row(name, 10, 210..<214) == "88 88 AA 44")
        #expect(row(date, 10, 0..<4) == "66 FF CC CC" && row(date, 10, 174..<178) == "CC CC 88 33")
        #expect(row(name, 0, 212..<214) == "11 22" && row(name, 1, 212..<214) == "77 44")
        #expect(row(name, 19, 0..<3) == "11 77 AA" && row(name, 20, 0..<2) == "22 44")
        #expect(row(date, 0, 176..<178) == "66 55" && row(date, 1, 175..<178) == "FF CC 33")
        #expect(row(date, 19, 0..<3) == "66 CC 88" && row(date, 20, 0..<2) == "55 33")
        #expect(ink(name, 3..<200, 3..<18) == 44...67)
        #expect(ink(date, 3..<170, 3..<18) == 8...70)
        #expect(ink(size, 3..<62, 3..<18) == 41...59)
        #expect(name.rgb(44, 6) == black && name.rgb(44, 13) == black && name.rgb(44, 5) != black && name.rgb(44, 14) != black)
    }
    @Test func sortButtonMatchesMacOS9() {
        let r = CGRect(x: 0, y: 0, width: 15, height: 21)
        func draw(_ ascending: Bool, _ pressed: Bool = false) -> Canvas { Canvas(r.size, scale: 1) { skin.drawSortButton(in: r, ascending: ascending, pressed: pressed) } }
        let c = draw(true)
        #expect(row(c, 0, 0..<15) == Array(repeating: "66", count: 15).joined(separator: " "))
        #expect(row(c, 1, 0..<15) == "66 " + Array(repeating: "FF", count: 13).joined(separator: " ") + " CC")
        #expect(row(c, 6, 0..<15) == "66 FF CC CC CC CC CC 44 55 CC CC CC CC CC 88")
        #expect(row(c, 7, 0..<15) == "66 FF CC CC CC CC CC BB BB CC CC CC CC CC 88")
        #expect(row(c, 8, 0..<15) == "66 FF CC CC CC CC 44 22 22 00 CC CC CC CC 88")
        #expect(row(c, 10, 0..<15) == "66 FF CC CC CC 44 22 11 11 11 00 CC CC CC 88")
        #expect(row(c, 12, 0..<15) == "66 FF CC CC 44 22 11 11 11 11 11 00 CC CC 88")
        #expect(row(c, 19, 0..<15) == "66 CC " + Array(repeating: "88", count: 13).joined(separator: " "))
        #expect(row(c, 20, 0..<15) == "00 " + Array(repeating: "55", count: 14).joined(separator: " "))
        #expect(row(draw(false), 6, 4..<12) == row(c, 12, 4..<12))
        #expect(row(draw(true, true), 3, 0..<15) != row(c, 3, 0..<15))
    }
    @Test func closedTriangleMatchesMacOS9() {
        let c = triangle(expanded: false)
        let real = ["00 DD DD DD DD DD DD", "00 00 DD DD DD DD DD", "00 CCCCFF 00 DD DD DD DD", "00 CCCCFF 9999FF 00 DD DD DD",
                    "00 CCCCFF 9999FF 9999FF 00 DD DD", "00 CCCCFF 9999FF 9999FF 6666CC 00 DD", "00 CCCCFF 9999FF 6666CC 00 88 BB",
                    "00 CCCCFF 6666CC 00 88 BB DD", "00 9999FF 00 88 BB DD DD", "00 00 88 BB DD DD DD", "00 88 BB DD DD DD DD", "BB DD DD DD DD DD DD"]
        #expect((0..<12).map { row(c, $0, 4..<11) } == real)
    }
    @Test func openTriangleMatchesMacOS9() {
        let c = triangle(expanded: true)
        let light = Array(repeating: "CCCCFF", count: 6).joined(separator: " ")
        #expect(row(c, 3, 0..<13) == Array(repeating: "DD", count: 13).joined(separator: " "))
        #expect(row(c, 4, 0..<13) == Array(repeating: "00", count: 11).joined(separator: " ") + " DD DD")
        #expect(row(c, 5, 0..<13) == "DD 00 " + light + " 9999FF 00 88 BB DD")
        #expect(row(c, 6, 0..<13) == "DD DD 00 9999FF 9999FF 9999FF 9999FF 6666CC 00 88 BB DD DD")
        #expect(row(c, 7, 0..<13) == "DD DD DD 00 9999FF 9999FF 6666CC 00 88 BB DD DD DD")
        #expect(row(c, 8, 0..<13) == "DD DD DD DD 00 6666CC 00 88 BB DD DD DD DD")
        #expect(row(c, 9, 0..<13) == "DD DD DD DD DD 00 88 BB DD DD DD DD DD")
        #expect(row(c, 10, 0..<13) == "DD DD DD DD DD DD BB DD DD DD DD DD DD")
    }
    func triangle(expanded: Bool) -> Canvas {
        let r = CGRect(x: 0, y: 0, width: 13, height: 12)
        return Canvas(r.size, scale: 1) {
            skin.palette.listSorted.setFill()
            r.fill()
            skin.drawTriangle(in: r, expanded: expanded)
        }
    }
    @Test func listBackgroundMatchesMacOS9() {
        let r = CGRect(x: 0, y: 0, width: 60, height: 60)
        let c = Canvas(r.size, scale: 1) { skin.drawListBackground(in: r, sorted: 10..<30, rowLine: 18) }
        #expect(row(c, 5, 8..<12) == "EE EE DD DD" && row(c, 5, 28..<32) == "DD DD EE EE")
        #expect(column(c, 15, 16..<21) == "DD DD FF DD DD" && column(c, 50, 16..<21) == "EE EE FF EE EE")
    }
    /// The rules seen in docs/reference/icon-open.png and list-view.png: lines
    /// and dots stay one point wide at both sizes, and the shadow is included.
    @Test(arguments: [16, 32]) func openFolderIconIsFinelyDotted(size: Int) {
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        let c = Canvas(r.size, scale: 1) { skin.drawOpenFolderIcon(in: r) }
        func inside(_ x: Int, _ y: Int) -> Bool { (0..<size).contains(x) && (0..<size).contains(y) && c.rep.colorAt(x: x, y: y)!.alphaComponent > 0 }
        for y in 0..<size {
            for x in 0..<size where inside(x, y) {
                let isEdge = !inside(x - 1, y) || !inside(x + 1, y) || !inside(x, y - 1) || !inside(x, y + 1)
                #expect(hex(c.rgb(x, y)) == (isEdge || (x + 2 * (y % 2)) % 4 == 0 ? "00" : "CCCCFF"), "\(x), \(y)")
            }
        }
        // The shadow reaches past the folder's right side, but only low down.
        let part = size / 16
        #expect(inside(14 * part, 13 * part) && !inside(14 * part, 7 * part) && !inside(15 * part, 0))
        #expect(inside(0, 5 * part) && inside(5 * part, 8 * part))
    }
    /// The first column of each run of ink, then the last column, read from
    /// docs/reference/list-expanded.png.
    @Test(arguments: [
        ("Adobe® Photoshop® 6.0", [0, 6, 11, 17, 22, 28, 41, 48, 53, 58, 62, 67, 73, 78, 84, 90, 103, 110, 113, 117]),
        ("Apple Extras", [0, 7, 13, 19, 22, 31, 36, 42, 47, 52, 57, 60]),
        ("Application Registry", [0, 7, 13, 19, 23, 26, 31, 36, 41, 44, 50, 59, 65, 70, 76, 79, 84, 89, 94, 98]),
        ("Installer Logs", [1, 5, 10, 15, 19, 25, 29, 32, 38, 47, 52, 57, 62, 65]),
        ("Internet", [1, 5, 10, 14, 20, 26, 31, 36, 38]), ("Mozilla", [1, 9, 14, 20, 24, 28, 31, 34]),
        ("Profiles", [1, 8, 13, 18, 23, 27, 30, 35, 38]), ("System Folder", [0, 6, 12, 17, 21, 27, 39, 44, 50, 53, 58, 64, 67]),
        ("Utilities", [1, 7, 12, 16, 20, 23, 28, 31, 36, 39]), ("Web Pages", [0, 10, 16, 25, 31, 36, 41, 46, 49]),
    ]) func lettersAreSpacedAsInMacOS9(name: String, real: [Int]) throws {
        let raster = try #require(PixelText.raster(name, font.font, slanted: false))
        let ink = Set(raster.runs.flatMap { $0.rects.flatMap { Int($0.minX)..<Int($0.maxX) } }).sorted()
        #expect(ink.filter { !ink.contains($0 - 1) } + [ink.last!] == real)
    }
}
