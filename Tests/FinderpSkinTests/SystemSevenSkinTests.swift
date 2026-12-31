import AppKit
import Testing
@testable import FinderpSkin

/// Holds the skin to pixels read from a Mac OS 7.6 screen. The emulator it ran in
/// brightened everything, by raising each level to the power 0.7, so the colours
/// here are what System 7 asked for, as the Platinum ones are.
@MainActor @Suite struct SystemSevenSkinTests {
    let skin = SystemSevenSkin()
    var title: ResolvedFont { FontResolver.installed.resolve(.system, choice: nil, defaults: skin.defaultFonts) }
    var views: ResolvedFont { FontResolver.installed.resolve(.views, choice: nil, defaults: skin.defaultFonts) }

    static let key: [[Int]: Character] = [
        [0, 0, 0]: "#", [255, 255, 255]: ".", [0xEE, 0xEE, 0xEE]: "e", [0xDD, 0xDD, 0xDD]: "d", [0xBB, 0xBB, 0xBB]: "b", [0xAA, 0xAA, 0xAA]: "a",
        [0x88, 0x88, 0x88]: "8", [0x77, 0x77, 0x77]: "7", [0x55, 0x55, 0x55]: "5", [0xCC, 0xCC, 0xFF]: "L", [0x99, 0x99, 0xCC]: "M",
        [0x33, 0x33, 0x66]: "N", [0x66, 0x66, 0x99]: "G", [0x99, 0x99, 0xFF]: "V",
    ]
    func picture(_ c: Canvas, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> String {
        (y..<y + height).map { y in String((x..<x + width).map { Self.key[c.rgb($0, y)] ?? "?" }) }.joined(separator: "\n")
    }

    /// The window in the captures, with its shadow.
    func window(_ name: String, active: Bool, scale: Int = 1) -> Canvas {
        let frame = CGRect(x: 0, y: 0, width: 407, height: 264), bar = CGRect(x: 0, y: 0, width: 407, height: skin.metrics.titleBarHeight)
        return Canvas(CGSize(width: 408, height: 265), scale: scale) {
            NSColor.systemTeal.setFill()
            CGRect(x: 0, y: 0, width: 408, height: 265).fill()
            skin.drawFrame(frame, active: active)
            skin.drawTitle(name, icon: nil, in: bar, ridges: 24...383, font: title, active: active)
            if active {
                skin.drawBox(.close, in: CGRect(x: 9, y: 4, width: 11, height: 11), pressed: false)
                skin.drawBox(.zoom, in: CGRect(x: 387, y: 4, width: 11, height: 11), pressed: false)
            }
        }
    }
    @Test(arguments: [1, 2]) func titleBarMatchesSystem7(scale: Int) {
        let c = window("Infinite HD", active: true, scale: scale)
        #expect(picture(c, 0, 0, 24, 19) == Real.titleLeft)
        #expect(picture(c, 156, 0, 94, 19) == Real.titleMiddle)
        #expect(picture(c, 383, 0, 24, 19) == Real.titleRight)
    }
    @Test func inactiveTitleBarMatchesSystem7() {
        #expect(picture(window("Infinite HD", active: false), 164, 0, 80, 19) == Real.inactiveTitle)
    }
    @Test func onlyTheFrameOfAnInactiveWindowIsGrey() {
        let on = window("A", active: true), off = window("A", active: false)
        #expect(picture(on, 0, 100, 3, 1) == "#.." && picture(on, 404, 100, 4, 1) == "..##")
        #expect(picture(off, 0, 100, 3, 1) == "5.." && picture(off, 404, 100, 4, 1) == "..5#")
        // The shadow starts one point along each side.
        #expect(picture(on, 406, 0, 2, 2) == "#?\n##" && picture(on, 0, 263, 3, 2) == "###\n?##")
        #expect(picture(off, 0, 263, 3, 2) == "555\n?##")
    }
    @Test func pressedBoxesShowAStar() {
        let r = CGRect(x: 0, y: 0, width: 11, height: 11)
        for box in [TitleBarBox.close, .zoom] {
            let c = Canvas(r.size, scale: 1) { skin.drawBox(box, in: r, pressed: true) }
            #expect(picture(c, 0, 0, 11, 11) == Real.star)
        }
    }
    @Test func thereIsNoCollapseBox() {
        #expect(skin.boxes == [.close, .zoom])
        #expect(Set(PlatinumSkin().boxes) == Set(TitleBarBox.allCases))
    }
    @Test func growBoxMatchesSystem7() {
        let r = CGRect(x: 0, y: 0, width: 15, height: 15)
        #expect(picture(Canvas(r.size, scale: 1) { skin.drawGrowBox(in: r, active: true) }, 0, 0, 15, 15) == Real.growActive)
        let off = picture(Canvas(r.size, scale: 1) { skin.drawGrowBox(in: r, active: false) }, 0, 0, 15, 15)
        #expect(off == ([String(repeating: "#", count: 15)] + Array(repeating: "#" + String(repeating: ".", count: 14), count: 14)).joined(separator: "\n"))
    }

    // MARK: Scroll bars

    func bar(_ length: Int, vertical: Bool, knob: Range<CGFloat>?, pressed: ScrollerState.Arrow? = nil, active: Bool = true) -> Canvas {
        let r = CGRect(x: 0, y: 0, width: vertical ? 15 : length, height: vertical ? length : 15)
        return Canvas(r.size, scale: 1) { skin.drawScroller(ScrollerState(knob: knob, pressed: pressed), in: r, vertical: vertical, active: active) }
    }
    @Test func scrollBarsMatchSystem7() {
        let tall = bar(208, vertical: true, knob: 15..<31)
        #expect(picture(tall, 0, 0, 15, 36) == Real.verticalTop)
        #expect(picture(tall, 0, 180, 15, 28) == Real.verticalEnd)
        #expect(picture(bar(390, vertical: false, knob: 15..<31), 0, 0, 40, 15) == Real.horizontalStart)
    }
    @Test func scrollBarsWithNothingToScrollMatchSystem7() {
        let tall = bar(208, vertical: true, knob: nil), wide = bar(390, vertical: false, knob: nil)
        #expect(picture(tall, 0, 0, 15, 18) == Real.emptyTop)
        #expect(picture(tall, 0, 190, 15, 18) == Real.emptyEnd)
        #expect(picture(wide, 0, 0, 18, 15) == Real.emptyLeft)
        #expect(picture(wide, 372, 0, 18, 15) == Real.emptyRight)
    }
    @Test func inactiveScrollBarsAreOnlyALine() {
        let blank = "#" + String(repeating: ".", count: 14)
        #expect(Set(picture(bar(208, vertical: true, knob: 15..<31, active: false), 0, 0, 15, 208).split(separator: "\n").map(String.init)) == [blank])
    }
    /// The arrow turns black and nothing else changes.
    @Test func pressedArrowsTurnBlack() {
        for vertical in [true, false] {
            let up = bar(208, vertical: vertical, knob: 15..<31), size = vertical ? (15, 208) : (208, 15)
            let before = picture(up, 0, 0, size.0, size.1)
            for arrow in [ScrollerState.Arrow.back, .forward] {
                let after = picture(bar(208, vertical: vertical, knob: 15..<31, pressed: arrow), 0, 0, size.0, size.1)
                let changed = zip(before, after).filter { $0 != $1 }
                // The outline has 28 points and the inside 28.
                #expect(changed.count == 56 && changed.allSatisfy { "NM".contains($0.0) && $0.1 == "#" })
            }
        }
    }
    @Test func arrowsAreAtBothEndsAndTheBoxHasOneSize() {
        #expect(skin.metrics.arrowsAtBothEnds && skin.metrics.knobLength == 16)
        #expect(!PlatinumSkin().metrics.arrowsAtBothEnds && PlatinumSkin().metrics.knobLength == nil)
    }

    // MARK: The strip and lists

    func strip(_ text: StripText, width: Int = 405, buttons: CGFloat = 0, active: Bool = true) -> Canvas {
        let r = CGRect(x: 0, y: 0, width: width, height: Int(skin.metrics.infoBarHeight))
        return Canvas(r.size, scale: 1) {
            skin.drawInfoBar(in: r, active: active, showsGrid: true, isPopUp: false)
            skin.drawStripText(text, in: r, buttons: buttons, font: views, active: active)
        }
    }
    @Test(arguments: [true, false]) func stripMatchesSystem7(active: Bool) {
        let c = strip(StripText(status: "9 items", used: "1.2 GB in disk", available: "682 MB available"), active: active)
        #expect(picture(c, 0, 0, 52, 20) == Real.stripLeft)
        #expect(picture(c, 168, 0, 68, 20) == Real.stripMiddle)
        #expect(picture(c, 320, 0, 85, 20) == Real.stripRight)
    }
    /// Which points across have writing.
    func ink(_ c: Canvas, _ width: Int) -> [Int] { (0..<width).filter { x in (1..<16).contains { c.rgb(x, $0) == [0, 0, 0] } } }
    @Test func stripLeavesOutWhatDoesNotFit() {
        let text = StripText(status: "9 items", used: "1.2 GB in disk", available: "682 MB available")
        // Room for the first and last, then only for the first.
        let two = ink(strip(text, width: 160), 160), one = ink(strip(text, width: 100), 100)
        #expect(two.first == 9 && two.contains { $0 > 100 } && !two.contains { (50..<75).contains($0) })
        #expect(one.first == 9 && one.last! < 50)
    }
    @Test func stripKeepsClearOfTheButtons() {
        let c = ink(strip(StripText(status: "9 items", used: nil, available: "682 MB available"), width: 300, buttons: 35), 300)
        #expect(c.last! < 265)
    }
    @Test func notesHaveTheStripToThemselves() {
        let c = ink(strip(StripText(status: "9 items", used: "1.2 GB in disk", available: "682 MB available", note: "Stick: 5 GB")), 405)
        #expect(c.first! > 100 && c.last! < 300)
    }
    @Test func headingsMatchSystem7() {
        let r = CGRect(x: 0, y: 0, width: 200, height: skin.metrics.headerHeight)
        func draw(_ sorted: Bool) -> Canvas {
            Canvas(r.size, scale: 1) { skin.drawHeading("Name", in: r, sorted: sorted, alignment: .left, indent: skin.metrics.list.headingIndent, font: views) }
        }
        #expect(picture(draw(true), 32, 0, 34, 21) == Real.nameHeading)
        // Only the sorted one is underlined.
        let line = String(repeating: "#", count: 24)
        #expect(picture(draw(false), 32, 0, 34, 21) == Real.nameHeading.replacingOccurrences(of: "." + line + ".", with: String(repeating: ".", count: 26)))
    }
    @Test func trianglesMatchSystem7() {
        let r = CGRect(x: 0, y: 0, width: 13, height: 12)
        func draw(_ expanded: Bool) -> String {
            picture(Canvas(r.size, scale: 1) {
                NSColor.white.setFill()
                r.fill()
                skin.drawTriangle(in: r, expanded: expanded)
            }, 0, 0, 13, 12)
        }
        #expect(draw(false) == Real.shut)
        #expect(draw(true) == Real.open)
    }
    @Test func listsArePlainWhite() {
        let r = CGRect(x: 0, y: 0, width: 60, height: 40)
        let c = Canvas(r.size, scale: 1) { skin.drawListBackground(in: r, sorted: 10..<30, rowLine: 18) }
        #expect(Set(picture(c, 0, 0, 60, 40)) == [".", "\n"])
    }

    // MARK: Text

    /// The first column of each letter's place, read from the captures.
    @Test func genevaIsSpacedAsInSystem7() {
        func width(_ s: String) -> CGFloat { SkinText.width(SkinText.attributed(s, font: views, color: .black), font: views) }
        for (text, real) in [("Name", 24), ("Size", 19), ("Developer", 45), ("Control", 33), ("Extensions", 48), ("682 MB available", 78), ("1.2 GB in disk", 62), ("Another World", 65)] {
            #expect(width(text) == CGFloat(real), "\(text)")
        }
    }
    /// The letters whose original shapes the outline font lacks.
    /// The corrected points suit the font offered in `fonts`, as well as the one macOS has.
    @Test func theOfferedGenevaHasTheSameLetters() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../fonts/Geneva.ttf").standardizedFileURL
        let found = try #require(CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])
        let offered = CTFontCreateWithFontDescriptor(try #require(found.first), 9, nil) as NSFont
        let installed = try #require(NSFont(name: "Geneva", size: 9))
        func points(_ font: NSFont) -> Set<[Int]> {
            let rects = PixelText.raster("i j l y Utility Documents", font, slanted: false)?.runs.flatMap(\.rects) ?? []
            return Set(rects.flatMap { r in (Int(r.minX)..<Int(r.maxX)).map { [$0, Int(r.minY)] } })
        }
        #expect(!points(offered).isEmpty)
        #expect(points(offered) == points(installed))
    }

    @Test func genevaHasItsOriginalLetters() throws {
        func draw(_ s: String) -> String {
            let r = CGRect(x: 0, y: 0, width: 10, height: 12)
            return picture(Canvas(r.size, scale: 1) {
                NSColor.white.setFill()
                r.fill()
                SkinText.drawLine(SkinText.attributed(s, font: views, color: .black), in: r, font: views)
            }, 0, 3, 5, 9)
        }
        #expect(draw("y") == ".....\n.....\n#..#.\n#..#.\n#..#.\n#..#.\n.###.\n...#.\n.##..")
        #expect(draw("l") == "##...\n.#...\n.#...\n.#...\n.#...\n.#...\n.#...\n.....\n.....")
    }
    @Test func titlesHaveNoGreyEdges() {
        let c = window("Special Games, Quite Wide & Curved", active: true)
        #expect(!picture(c, 0, 0, 407, 19).contains("?"))
    }

    // MARK: Icons

    func icon(_ size: Int, _ draw: (CGRect) -> Void) -> Canvas {
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        return Canvas(r.size, scale: 1) { draw(r) }
    }
    func alpha(_ c: Canvas, _ x: Int, _ y: Int) -> CGFloat { c.rep.colorAt(x: x, y: y)!.alphaComponent }
    @Test(arguments: [16, 32, 64, 128]) func iconsAreSolidWithClearCorners(size: Int) {
        let icons: [(String, (CGRect) -> Void)] = [
            ("folder", skin.drawFolderIcon), ("open", skin.drawOpenFolderIcon), ("disk", skin.drawDiskIcon), ("server", skin.drawServerIcon),
            ("computer", skin.drawComputerIcon), ("trash", { self.skin.drawTrashIcon(in: $0, isFull: false) }), ("full", { self.skin.drawTrashIcon(in: $0, isFull: true) }),
        ]
        for (name, draw) in icons {
            let c = icon(size, draw)
            #expect(alpha(c, size / 2, size * 9 / 16) == 1, "\(name)")
            #expect(alpha(c, 0, 0) == 0 && alpha(c, size - 1, 0) == 0, "\(name)")
        }
    }
    @Test func smallFoldersArePlain() {
        let seen = Set(picture(icon(16, skin.drawFolderIcon), 0, 0, 16, 16)).subtracting(["\n"])
        #expect(seen.isSubset(of: ["#", "."]))
    }
    @Test func openFoldersKeepTheirShapeAndFillWithDots() {
        for size in [16, 32] {
            let shut = icon(size, skin.drawFolderIcon), open = icon(size, skin.drawOpenFolderIcon)
            for y in 0..<size { for x in 0..<size { #expect((alpha(shut, x, y) > 0) == (alpha(open, x, y) > 0), "\(x), \(y)") } }
            #expect(picture(open, 0, 0, size, size) != picture(shut, 0, 0, size, size))
        }
    }
    @Test func aFullTrashLooksDifferent() {
        #expect(picture(icon(32) { skin.drawTrashIcon(in: $0, isFull: true) }, 0, 0, 32, 32) != picture(icon(32) { skin.drawTrashIcon(in: $0, isFull: false) }, 0, 0, 32, 32))
    }

    /// Read from the captures. Each letter is a colour in `key`.
    enum Real {
        static let titleLeft = """
            ########################
            #LLLLLLLLLLLLLLLLLLLLLLL
            #Leeeeeeeeeeeeeeeeeeeeee
            #Leeeeeeeeeeeeeeeeeeeeee
            #L777777eNNNNNNNNNNNe777
            #LeeeeeeeNLLLLLLLLLLeeee
            #L777777eNLaaaaaaaNLe777
            #LeeeeeeeNLaaaaaaaNLeeee
            #L777777eNLaaaaaaaNLe777
            #LeeeeeeeNLaaaaaaaNLeeee
            #L777777eNLaaaaaaaNLe777
            #LeeeeeeeNLaaaaaaaNLeeee
            #L777777eNLaaaaaaaNLe777
            #LeeeeeeeNLNNNNNNNNLeeee
            #L777777eNLLLLLLLLLLe777
            #Leeeeeeeeeeeeeeeeeeeeee
            #Leeeeeeeeeeeeeeeeeeeeee
            #MMMMMMMMMMMMMMMMMMMMMMM
            ########################
            """
        static let titleMiddle = """
            ##############################################################################################
            LLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLL
            eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
            eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
            777777eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee777777
            eeeeeeeeeeeeee##eeeeeeeeeeeee###e##eeeeeeeeee##eee##eeeeeeeeeeeeeee##ee##ee#####eeeeeeeeeeeeee
            777777eeeeeeee##eeeeeeeeeeee##eeeeeeeeeeeeeeeeeeee##eeeeeeeeeeeeeee##ee##ee##ee##eeeeeee777777
            eeeeeeeeeeeeee##eee#####eee####ee##ee#####eee##ee####eee####eeeeeee##ee##ee##ee##eeeeeeeeeeeee
            777777eeeeeeee##eee##ee##eee##eee##ee##ee##ee##eee##eee##ee##eeeeee##ee##ee##ee##eeeeeee777777
            eeeeeeeeeeeeee##eee##ee##eee##eee##ee##ee##ee##eee##eee##ee##eeeeee######ee##ee##eeeeeeeeeeeee
            777777eeeeeeee##eee##ee##eee##eee##ee##ee##ee##eee##eee######eeeeee##ee##ee##ee##eeeeeee777777
            eeeeeeeeeeeeee##eee##ee##eee##eee##ee##ee##ee##eee##eee##eeeeeeeeee##ee##ee##ee##eeeeeeeeeeeee
            777777eeeeeeee##eee##ee##eee##eee##ee##ee##ee##eee##eee##eee#eeeeee##ee##ee##ee##eeeeeee777777
            eeeeeeeeeeeeee##eee##ee##eee##eee##ee##ee##ee##eeee##eee####eeeeeee##ee##ee#####eeeeeeeeeeeeee
            777777eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee777777
            eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
            eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
            MMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMM
            ##############################################################################################
            """
        static let titleRight = """
            ########################
            LLLLLLLLLLLLLLLLLLLLLLM#
            eeeeeeeeeeeeeeeeeeeeeeM#
            eeeeeeeeeeeeeeeeeeeeeeM#
            777eNNNNNNNNNNNe777777M#
            eeeeNLLLLLLLLLLeeeeeeeM#
            777eNLaaaaNaaNLe777777M#
            eeeeNLaaaaNaaNLeeeeeeeM#
            777eNLaaaaNaaNLe777777M#
            eeeeNLaaaaNaaNLeeeeeeeM#
            777eNLNNNNNaaNLe777777M#
            eeeeNLaaaaaaaNLeeeeeeeM#
            777eNLaaaaaaaNLe777777M#
            eeeeNLNNNNNNNNLeeeeeeeM#
            777eNLLLLLLLLLLe777777M#
            eeeeeeeeeeeeeeeeeeeeeeM#
            eeeeeeeeeeeeeeeeeeeeeeM#
            MMMMMMMMMMMMMMMMMMMMMMM#
            ########################
            """
        static let inactiveTitle = """
            55555555555555555555555555555555555555555555555555555555555555555555555555555555
            ................................................................................
            ................................................................................
            ................................................................................
            ................................................................................
            ......88.............888.88..........88...88...............88..88..88888........
            ......88............88....................88...............88..88..88..88.......
            ......88...88888...8888..88..88888...88..8888...8888.......88..88..88..88.......
            ......88...88..88...88...88..88..88..88...88...88..88......88..88..88..88.......
            ......88...88..88...88...88..88..88..88...88...88..88......888888..88..88.......
            ......88...88..88...88...88..88..88..88...88...888888......88..88..88..88.......
            ......88...88..88...88...88..88..88..88...88...88..........88..88..88..88.......
            ......88...88..88...88...88..88..88..88...88...88...8......88..88..88..88.......
            ......88...88..88...88...88..88..88..88....88...8888.......88..88..88888........
            ................................................................................
            ................................................................................
            ................................................................................
            ................................................................................
            55555555555555555555555555555555555555555555555555555555555555555555555555555555
            """
        static let growActive = """
            ###############
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #eeNNNNNNeeeeee
            #eeNLLLLLNNNNee
            #eeNLbbbNLLLLee
            #eeNLbbbNaaaNee
            #eeNLbbbNaaaNee
            #eeNLNNNNaaaNee
            #eeeNLaaaaaaNee
            #eeeNLaaaaaaNee
            #eeeNLaaaaaaNee
            #eeeNLNNNNNNNee
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            """
        static let verticalTop = """
            #.............7
            #.dddddddddddd7
            #.dddddNdddddd7
            #.ddddNMNddddd7
            #.dddNMMMNdddd7
            #.ddNMMMMMNddd7
            #.dNMMMMMMMNdd7
            #.NNNNMMMNNNNd7
            #.dddNMMMNdddd7
            #.dddNMMMNdddd7
            #.dddNMMMNdddd7
            #.dddNNNNNdddd7
            #.dddddddddddd7
            #77777777777777
            ###############
            #55555555555555
            #LLLLLLLLLLLLLN
            #LaaaaaaaaaaaaN
            #LaaaMMMMMMaaaN
            #LaaaLLLLLLaaaN
            #LaaaGGGGGGaaaN
            #LaaaLLLLLLaaaN
            #LaaaGGGGGGaaaN
            #LaaaLLLLLLaaaN
            #LaaaGGGGGGaaaN
            #LaaaLLLLLLaaaN
            #LaaaGGGGGGaaaN
            #LaaaLLLLLLaaaN
            #LaaaaaaaaaaaaN
            #LaaaaaaaaaaaaN
            #NNNNNNNNNNNNNN
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            """
        static let verticalEnd = """
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            #ddd7ddd7ddd7dd
            #d7ddd7ddd7ddd7
            ###############
            #.............7
            #.dddddddddddd7
            #.dddNNNNNdddd7
            #.dddNMMMNdddd7
            #.dddNMMMNdddd7
            #.dddNMMMNdddd7
            #.NNNNMMMNNNNd7
            #.dNMMMMMMMNdd7
            #.ddNMMMMMNddd7
            #.dddNMMMNdddd7
            #.ddddNMNddddd7
            #.dddddNdddddd7
            #.dddddddddddd7
            #77777777777777
            """
        static let horizontalStart = """
            ########################################
            .............7#5LLLLLLLLLLLLLLNddd7ddd7d
            .ddddddNddddd7#5LaaaaaaaaaaaaaNd7ddd7ddd
            .dddddNNddddd7#5LaaaaaaaaaaaaaNddd7ddd7d
            .ddddNMNddddd7#5LaaaaaaaaaaaaaNd7ddd7ddd
            .dddNMMNNNNNd7#5LaMLGLGLGLGLaaNddd7ddd7d
            .ddNMMMMMMMNd7#5LaMLGLGLGLGLaaNd7ddd7ddd
            .dNMMMMMMMMNd7#5LaMLGLGLGLGLaaNddd7ddd7d
            .ddNMMMMMMMNd7#5LaMLGLGLGLGLaaNd7ddd7ddd
            .dddNMMNNNNNd7#5LaMLGLGLGLGLaaNddd7ddd7d
            .ddddNMNddddd7#5LaMLGLGLGLGLaaNd7ddd7ddd
            .dddddNNddddd7#5LaaaaaaaaaaaaaNddd7ddd7d
            .ddddddNddddd7#5LaaaaaaaaaaaaaNd7ddd7ddd
            .dddddddddddd7#5LaaaaaaaaaaaaaNddd7ddd7d
            77777777777777#5NNNNNNNNNNNNNNNd7ddd7ddd
            """
        static let emptyTop = """
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #eeeeee77eeeeee
            #eeeee7ee7eeeee
            #eeee7eeee7eeee
            #eee7eeeeee7eee
            #ee7eeeeeeee7ee
            #e7777eeee7777e
            #eeee7eeee7eeee
            #eeee7eeee7eeee
            #eeee7eeee7eeee
            #eeee777777eeee
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #77777777777777
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            """
        static let emptyEnd = """
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #77777777777777
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            #eeee777777eeee
            #eeee7eeee7eeee
            #eeee7eeee7eeee
            #eeee7eeee7eeee
            #e7777eeee7777e
            #ee7eeeeeeee7ee
            #eee7eeeeee7eee
            #eeee7eeee7eeee
            #eeeee7ee7eeeee
            #eeeeee77eeeeee
            #eeeeeeeeeeeeee
            #eeeeeeeeeeeeee
            """
        static let emptyLeft = """
            ##################
            eeeeeeeeeeeeee7eee
            eeeeee7eeeeeee7eee
            eeeee77eeeeeee7eee
            eeee7e7eeeeeee7eee
            eee7ee77777eee7eee
            ee7eeeeeee7eee7eee
            e7eeeeeeee7eee7eee
            e7eeeeeeee7eee7eee
            ee7eeeeeee7eee7eee
            eee7ee77777eee7eee
            eeee7e7eeeeeee7eee
            eeeee77eeeeeee7eee
            eeeeee7eeeeeee7eee
            eeeeeeeeeeeeee7eee
            """
        static let emptyRight = """
            ##################
            eee7eeeeeeeeeeeeee
            eee7eeeeeee7eeeeee
            eee7eeeeeee77eeeee
            eee7eeeeeee7e7eeee
            eee7eee77777ee7eee
            eee7eee7eeeeeee7ee
            eee7eee7eeeeeeee7e
            eee7eee7eeeeeeee7e
            eee7eee7eeeeeee7ee
            eee7eee77777ee7eee
            eee7eeeeeee7e7eeee
            eee7eeeeeee77eeeee
            eee7eeeeeee7eeeeee
            eee7eeeeeeeeeeeeee
            """
        static let nameHeading = """
            ##################################
            ..................................
            ..................................
            ..................................
            ..................................
            ..................................
            .....##..#........................
            .....##..#........................
            .....#.#.#..##..###.##...##.......
            .....#.#.#....#.#..#..#.#..#......
            .....#..##..###.#..#..#.####......
            .....#..##.#..#.#..#..#.#.........
            .....#...#..###.#..#..#..##.......
            ..................................
            .....########################.....
            ..................................
            ..................................
            ..................................
            ##################################
            ..................................
            ##################################
            """
        static let shut = """
            .............
            ....#........
            ....##.......
            ....#V#......
            ....#.V#.....
            ....#V.V#....
            ....#.V.V#...
            ....#V.V#....
            ....#.V#.....
            ....#V#......
            ....##.......
            ....#........
            """
        static let open = """
            .............
            .............
            .............
            .............
            ###########..
            .#V.V.V.V#...
            ..#V.V.V#....
            ...#V.V#.....
            ....#V#......
            .....#.......
            .............
            .............
            """
        static let stripLeft = """
            ....................................................
            ....................................................
            ....................................................
            ....................................................
            ....................................................
            ..........###......#..#.............................
            .........#...#........#.............................
            .........#...#....##.###..##..###.##...###..........
            ..........####.....#..#..#..#.#..#..#.#.............
            .............#.....#..#..####.#..#..#..##...........
            ............#......#..#..#....#..#..#....#..........
            ..........##.......#...#..##..#..#..#.###...........
            ....................................................
            ....................................................
            ....................................................
            ....................................................
            ....................................................
            ####################################################
            ....................................................
            ####################################################
            """
        static let stripMiddle = """
            ....................................................................
            ....................................................................
            ....................................................................
            ....................................................................
            ....................................................................
            .....#.......###......###..####......#............#..#......#.......
            ....##......#...#....#...#.#...#..................#.........#.......
            .....#..........#....#.....#...#....##.###......###.##..###.#..#....
            .....#.........#.....#..##.####......#.#..#....#..#..#.#....#.#.....
            .....#........#......#...#.#...#.....#.#..#....#..#..#..##..##......
            .....#.......#.......#...#.#...#.....#.#..#....#..#..#....#.#.#.....
            .....#....#.#####.....###..####......#.#..#.....###..#.###..#..#....
            ....................................................................
            ....................................................................
            ....................................................................
            ....................................................................
            ....................................................................
            ####################################################################
            ....................................................................
            ####################################################################
            """
        static let stripRight = """
            .....................................................................................
            .....................................................................................
            .....................................................................................
            .....................................................................................
            .....................................................................................
            .....##...###...###.....#.....#.####......................#.##......#....##..........
            ....#....#...#.#...#....##...##.#...#........................#......#.....#..........
            ...#.....#...#.....#....#.#.#.#.#...#.....##..#...#..##..##..#..##..###...#..##......
            ...####...###.....#.....#..#..#.####........#..#.#.....#..#..#....#.#..#..#.#..#.....
            ...#...#.#...#...#......#.....#.#...#.....###..#.#...###..#..#..###.#..#..#.####.....
            ...#...#.#...#..#.......#.....#.#...#....#..#...#...#..#..#..#.#..#.#..#..#.#........
            ....###...###..#####....#.....#.####......###...#....###..#..#..###.###...#..##......
            .....................................................................................
            .....................................................................................
            .....................................................................................
            .....................................................................................
            .....................................................................................
            #####################################################################################
            .....................................................................................
            #####################################################################################
            """
        static let star = """
            ###########
            #LLLL#LLLL#
            #L#LL#LL#L#
            #LL#L#L#LL#
            #LLLLLLLLL#
            ####LLL####
            #LLLLLLLLL#
            #LL#L#L#LL#
            #L#LL#LL#L#
            #LLLL#LLLL#
            ###########
            """
    }
}
