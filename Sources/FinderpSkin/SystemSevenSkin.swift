import AppKit

/// The look of System 7 in colour, drawn fresh. Colours and positions were
/// measured from a Mac OS 7.6 screen, and the tests hold them to it.
@MainActor
public final class SystemSevenSkin: Skin {
    public let id = "system7"
    public let name = "System 7"
    public let metrics = SkinMetrics(titleBarHeight: 19, border: 1, boxSize: 11, boxInset: 9, scrollerWidth: 15, infoBarHeight: 20, headerHeight: 21, shadow: 1, growReach: 0,
                                     arrowsAtBothEnds: true, knobLength: 16,
                                     list: ListMetrics(triangle: 2, icon: 18, text: 37, headingIndent: 37, rowHeight: 16, rowLine: 0),
                                     popUp: PopUpMetrics(tabHeight: 18, tabInset: 4, top: 19, border: 1, bottom: 1))
    public let defaultFonts = SkinFonts(system: FontChoice(family: "Chicago", size: 12, smooth: false), views: FontChoice(family: "Geneva", size: 9, smooth: false), greysEdges: false)
    public let palette: SkinPalette
    public let boxes: [TitleBarBox] = [.close, .zoom]
    public let hasSortButton = false

    /// The letters used in the pictures below.
    private static let colors: [Character: NSColor] = [
        "#": NSColor(hex: 0x000000), ".": NSColor(hex: 0xFFFFFF), "e": NSColor(hex: 0xEEEEEE), "d": NSColor(hex: 0xDDDDDD), "b": NSColor(hex: 0xBBBBBB),
        "a": NSColor(hex: 0xAAAAAA), "8": NSColor(hex: 0x888888), "7": NSColor(hex: 0x777777), "5": NSColor(hex: 0x555555),
        "L": NSColor(hex: 0xCCCCFF), "M": NSColor(hex: 0x9999CC), "G": NSColor(hex: 0x666699), "N": NSColor(hex: 0x333366), "V": NSColor(hex: 0x9999FF),
    ]
    private func color(_ letter: Character) -> NSColor { Self.colors[letter] ?? .clear }

    public init() {
        let c = Self.colors, white = c["."]!, black = c["#"]!
        palette = SkinPalette(window: white, content: white, text: black, inactiveText: c["8"]!, selection: black, selectedText: white,
                              line: black, list: white, listSorted: white, listLine: white)
    }

    // MARK: Window

    public func drawFrame(_ r: CGRect, active: Bool) {
        // The shadow starts one point along each side.
        fill(CGRect(x: r.maxX, y: r.minY + 1, width: 1, height: r.height), "#")
        fill(CGRect(x: r.minX + 1, y: r.maxY, width: r.width, height: 1), "#")
        fill(r, active ? "#" : "5")
        let bar = CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 2, height: metrics.titleBarHeight - 2)
        fill(CGRect(x: bar.minX, y: r.minY + metrics.titleBarHeight, width: bar.width, height: max(0, r.height - metrics.titleBarHeight - 1)), ".")
        guard active else { return fill(bar, ".") }
        fill(bar, "e")
        fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: 1), "L")
        fill(CGRect(x: bar.minX, y: bar.minY, width: 1, height: bar.height), "L")
        fill(CGRect(x: bar.maxX - 1, y: bar.minY, width: 1, height: bar.height), "M")
        fill(CGRect(x: bar.minX, y: bar.maxY - 1, width: bar.width, height: 1), "M")
        // Six lines, stopping one point short of each box.
        let inner = r.minX + 2..<r.maxX - 2, box = metrics.boxInset, end = box + metrics.boxSize + 1
        for i in 0..<6 {
            let y = r.minY + 4 + CGFloat(i) * 2
            for (from, to) in [(inner.lowerBound, r.minX + box - 1), (r.minX + end, r.maxX - end), (r.maxX - box + 1, inner.upperBound)] where to > from {
                fill(CGRect(x: from, y: y, width: to - from, height: 1), "7")
            }
        }
    }

    public func titleLayout(_ title: String, hasIcon: Bool, in bar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont) -> TitleLayout {
        let gap: CGFloat = 6, available = max(0, ridges.upperBound - ridges.lowerBound - 2 * gap)
        let width = min(available, SkinText.width(SkinText.attributed(title, font: font, color: palette.text), font: font))
        // Centred in the window unless the boxes are in the way. System 7 had no icon here.
        let x = max(ridges.lowerBound + gap, min(floor(bar.midX - width / 2), ridges.upperBound - gap - width))
        return TitleLayout(icon: nil, text: CGRect(x: x, y: bar.minY, width: width, height: bar.height),
                           clear: CGRect(x: x - gap, y: bar.minY, width: width + 2 * gap, height: bar.height))
    }

    public func drawTitle(_ title: String, icon: NSImage?, in bar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont, active: Bool) {
        let layout = titleLayout(title, hasIcon: false, in: bar, ridges: ridges, font: font)
        if active { fill(CGRect(x: layout.clear.minX, y: bar.minY + 2, width: layout.clear.width, height: bar.height - 4), "e") }
        SkinText.drawLine(SkinText.attributed(title, font: font, color: active ? palette.text : palette.inactiveText), in: layout.text, font: font)
    }

    public func drawBox(_ box: TitleBarBox, in rect: CGRect, pressed: Bool) {
        if pressed {
            return paint(["###########", "#LLLL#LLLL#", "#L#LL#LL#L#", "#LL#L#L#LL#", "#LLLLLLLLL#", "####LLL####",
                          "#LLLLLLLLL#", "#LL#L#L#LL#", "#L#LL#LL#L#", "#LLLL#LLLL#", "###########"], at: rect.origin)
        }
        let inside = String(repeating: "a", count: 7), zoom = "aaaaNaa"
        let middle = box == .zoom ? Array(repeating: zoom, count: 4) + ["NNNNNaa", inside, inside] : Array(repeating: inside, count: 7)
        paint(["NNNNNNNNNNN", "NLLLLLLLLLL"] + middle.map { "NL" + $0 + "NL" } + ["NLNNNNNNNNL", "NLLLLLLLLLL"], at: rect.origin)
    }

    public func drawGrowBox(in rect: CGRect, active: Bool) {
        fill(rect, active ? "e" : ".")
        fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1), "#")
        fill(CGRect(x: rect.minX, y: rect.minY, width: 1, height: rect.height), "#")
        guard active else { return }
        paint(["NNNNNN", "NLLLLLNNNN", "NLbbbNLLLL", "NLbbbNaaaN", "NLbbbNaaaN", "NLNNNNaaaN", " NLaaaaaaN", " NLaaaaaaN", " NLaaaaaaN", " NLNNNNNNN"],
              at: CGPoint(x: rect.minX + 3, y: rect.minY + 3))
    }

    public func drawInfoBar(in rect: CGRect, active: Bool, showsGrid: Bool, isPopUp: Bool) {
        fill(rect, ".")
        if isPopUp, active { drawGrips(in: rect) { $0 % 3 == 2 ? "7" : nil } }
        doubleLine(below: rect)
    }

    /// The two lines at the end of the strip, and of a list's headings.
    private func doubleLine(below rect: CGRect) {
        for y in [rect.maxY - 3, rect.maxY - 1] { fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 1), "#") }
    }

    public func drawStripText(_ text: StripText, in rect: CGRect, buttons: CGFloat, font: ResolvedFont, active: Bool) {
        // System 7 left this black in inactive windows.
        func line(_ string: String, _ alignment: NSTextAlignment) -> NSAttributedString { SkinText.attributed(string, font: font, color: palette.text, alignment: alignment) }
        func width(_ string: String?) -> CGFloat { string.map { SkinText.width(line($0, .left), font: font) } ?? 0 }
        let area = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 3), gap: CGFloat = 10
        let left = area.minX + 9, right = area.maxX - 4 - buttons
        guard right > left else { return }
        if let note = text.note {
            let side = max(9, buttons + 4)
            return SkinText.drawLine(line(note, .center), in: area.insetBy(dx: min(side, area.width / 2), dy: 0), font: font)
        }
        SkinText.drawLine(line(text.status, .left), in: CGRect(x: left, y: area.minY, width: right - left, height: area.height), font: font)
        let end = left + width(text.status) + gap, start = right - width(text.available)
        guard let available = text.available, start >= end else { return }
        SkinText.drawLine(line(available, .right), in: CGRect(x: start, y: area.minY, width: right - start, height: area.height), font: font)
        guard let used = text.used else { return }
        let size = width(used), x = floor(area.midX - size / 2)
        guard x >= end, x + size + gap <= start else { return }
        SkinText.drawLine(line(used, .left), in: CGRect(x: x, y: area.minY, width: size, height: area.height), font: font)
    }

    /// System 7 had no such buttons.
    public func drawTravelButton(in rect: CGRect, forward: Bool, enabled: Bool, pressed: Bool) {
        if pressed { fill(rect, "#") }
        let x = floor(rect.midX) - 2, middle = floor(rect.midY)
        for i in 0..<4 {
            let half = CGFloat(forward ? 4 - i : i + 1)
            fill(CGRect(x: x + CGFloat(i), y: middle - half, width: 1, height: 2 * half), pressed ? "." : enabled ? "#" : "a")
        }
    }

    // MARK: Pop-up windows. System 7 had none, so these are ours.

    /// Diagonal lines, two points from the ends of the bar.
    private func drawGrips(in bar: CGRect, _ color: (Int) -> Character?) {
        for y in 0..<12 {
            for x in 0..<(12 - y) {
                guard let color = color(x + y) else { continue }
                for left in [bar.minX + 2 + CGFloat(x), bar.maxX - 3 - CGFloat(x)] { fill(CGRect(x: left, y: bar.minY + 2 + CGFloat(y), width: 1, height: 1), color) }
            }
        }
    }

    public func popUpTabWidth(_ title: String, hasIcon: Bool, font: ResolvedFont) -> CGFloat {
        // Its title bars had no icon either.
        SkinText.width(SkinText.attributed(title, font: font, color: palette.text), font: font) + 24
    }

    public func drawPopUp(tab t: CGRect, body: CGRect?, active: Bool) {
        if let b = body {
            fill(CGRect(x: b.maxX, y: b.minY + 1, width: 1, height: b.height - 1), "#")
            fill(b, active ? "#" : "5")
            fill(CGRect(x: b.minX + 1, y: b.minY + 1, width: b.width - 2, height: b.height - 2), ".")
        }
        let edge: Character = active ? "#" : "5"
        fill(CGRect(x: t.maxX, y: t.minY + 3, width: 1, height: t.height - 3), "#")
        fill(CGRect(x: t.minX + 2, y: t.minY, width: t.width - 4, height: 1), edge)
        fill(CGRect(x: t.minX + 1, y: t.minY + 1, width: t.width - 2, height: 1), edge)
        fill(CGRect(x: t.minX, y: t.minY + 2, width: t.width, height: t.height - 2), edge)
        // The tab opens into the window.
        let inside = CGRect(x: t.minX + 1, y: t.minY + 2, width: t.width - 2, height: t.height - 2 + (body == nil ? 0 : 1))
        fill(inside, active ? "e" : ".")
        fill(CGRect(x: t.minX + 2, y: t.minY + 1, width: t.width - 4, height: 1), active ? "L" : ".")
        guard active else { return }
        fill(CGRect(x: inside.minX, y: inside.minY, width: 1, height: inside.height), "L")
        fill(CGRect(x: inside.maxX - 1, y: inside.minY, width: 1, height: inside.height), "M")
    }

    public func drawPopUpTitle(_ title: String, icon: NSImage?, in tab: CGRect, font: ResolvedFont, active: Bool, isTarget: Bool) {
        // With no icon to darken, the whole tab is.
        if isTarget { fill(CGRect(x: tab.minX + 1, y: tab.minY + 2, width: tab.width - 2, height: tab.height - 2), "#") }
        SkinText.drawLine(SkinText.attributed(title, font: font, color: isTarget ? .white : active ? palette.text : palette.inactiveText),
                          in: CGRect(x: tab.minX + 12, y: tab.minY, width: max(0, tab.width - 24), height: tab.height), font: font)
    }

    public func drawPopUpCorner(in r: CGRect, active: Bool) {
        fill(r, "#")
        fill(CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 1, height: r.height - 1), active ? "e" : ".")
    }

    // MARK: Scrolling

    /// The arrow that points up, in its button. The others are this one turned.
    private static let arrow = [
        ".............7", ".dddddddddddd7", ".dddddNdddddd7", ".ddddNMNddddd7", ".dddNMMMNdddd7", ".ddNMMMMMNddd7", ".dNMMMMMMMNdd7",
        ".NNNNMMMNNNNd7", ".dddNMMMNdddd7", ".dddNMMMNdddd7", ".dddNMMMNdddd7", ".dddNNNNNdddd7", ".dddddddddddd7", "77777777777777",
    ].map(Array.init)
    /// The same with nothing to scroll.
    private static let faintArrow = [
        "              ", "              ", "      77      ", "     7  7     ", "    7    7    ", "   7      7   ", "  7        7  ",
        " 7777    7777 ", "    7    7    ", "    7    7    ", "    7    7    ", "    777777    ", "              ", "              ",
    ].map(Array.init)

    public func drawScroller(_ scroller: ScrollerState, in rect: CGRect, vertical: Bool, active: Bool) {
        // Described as if vertical. A horizontal bar swaps the two directions.
        func paint(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ letter: Character) {
            guard w > 0, h > 0 else { return }
            fill(vertical ? CGRect(x: rect.minX + x, y: rect.minY + y, width: w, height: h)
                : CGRect(x: rect.minX + y, y: rect.minY + x, width: h, height: w), letter)
        }
        let length = vertical ? rect.height : rect.width, breadth = (vertical ? rect.width : rect.height) - 1
        let arrow = ScrollerState.arrowLength, on = scroller.knob != nil
        paint(0, 0, breadth + 1, length, !active ? "." : on ? "d" : "e")
        defer { paint(0, 0, 1, length, "#") }
        guard active, length >= 2 * arrow else { return }

        if let knob = scroller.knob {
            // Grey dots, in the same places wherever the box is.
            for y in Int(arrow)..<Int(length - arrow) {
                if vertical {
                    for x in stride(from: y % 2 == 1 ? CGFloat(4) : 2, through: breadth, by: 4) { paint(x, CGFloat(y), 1, 1, "7") }
                } else if y % 2 == 0 {
                    for x in stride(from: y % 4 == 2 ? CGFloat(1) : 2, through: breadth, by: 2) { paint(x, CGFloat(y), 1, 1, "7") }
                }
            }
            let k = knob.lowerBound, size = knob.upperBound - k
            paint(1, k, breadth, size, "a")
            paint(1, k + 1, breadth, 1, "L")
            paint(1, k + 1, 1, size - 1, "L")
            paint(breadth, k + 1, 1, size - 1, "N")
            paint(1, k + size - 1, breadth, 1, "N")
            paint(1, k, breadth, 1, "5")
            if size >= 16 {
                for i in 0..<10 { paint(5, k + 3 + CGFloat(i), 6, 1, i == 0 ? "M" : i % 2 == 1 ? "L" : "G") }
            }
        }

        paint(1, arrow - 1, breadth, 1, on ? "#" : "7")
        paint(1, length - arrow, breadth, 1, on ? "#" : "7")
        for (which, start) in [(ScrollerState.Arrow.back, 0), (.forward, length - arrow + 1)] {
            let picture = on ? Self.arrow : Self.faintArrow
            for y in 0..<14 {
                for x in 0..<14 {
                    // The shading stays put while the arrow turns.
                    var from = which == .back ? y : 13 - y
                    if on, x == 0 || y == 0 || x == 13 || y == 13 { from = y }
                    // The faint arrow sits one point nearer the end when it points sideways.
                    if !on, !vertical { from = min(13, from + 1) }
                    let letter = picture[from][x], isArrow = letter == "N" || letter == "M"
                    if letter != " " { paint(1 + CGFloat(x), start + CGFloat(y), 1, 1, isArrow && scroller.pressed == which ? "#" : letter) }
                }
            }
        }
    }

    // MARK: Lists

    public func drawHeading(_ title: String, in r: CGRect, sorted: Bool, alignment: NSTextAlignment, indent: CGFloat, font: ResolvedFont) {
        fill(r, ".")
        fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1), "#")
        doubleLine(below: r)
        let area = CGRect(x: r.minX + indent, y: r.minY + 1, width: max(0, r.width - indent - 5), height: r.height - 4)
        guard !title.isEmpty, area.width > 0 else { return }
        let text = SkinText.attributed(title, font: font, color: palette.text, alignment: alignment)
        SkinText.drawLine(text, in: area, font: font)
        guard sorted else { return }
        let width = min(area.width, SkinText.width(text, font: font))
        let y = area.minY + floor((area.height - SkinText.lineHeight(font)) / 2) + SkinText.ascent(font) + 1
        if y < r.maxY - 3 { fill(CGRect(x: alignment == .right ? area.maxX - width : area.minX, y: y, width: width, height: 1), "#") }
    }

    /// Only more of the headings, as System 7 had no such button.
    public func drawSortButton(in r: CGRect, ascending: Bool, pressed: Bool) {
        drawHeading("", in: r, sorted: false, alignment: .left, indent: 0, font: ResolvedFont(font: .systemFont(ofSize: 9), family: nil, requested: "", smooth: false))
    }

    public func drawTriangle(in rect: CGRect, expanded: Bool) {
        let shut = ["", "    #", "    ##", "    #V#", "    #.V#", "    #V.V#", "    #.V.V#", "    #V.V#", "    #.V#", "    #V#", "    ##", "    #"]
        let open = ["", "", "", "", "###########", " #V.V.V.V#", "  #V.V.V#", "   #V.V#", "    #V#", "     #"]
        paint(expanded ? open : shut, at: rect.origin)
    }

    public func drawListBackground(in rect: CGRect, sorted: Range<CGFloat>?, rowLine: CGFloat?) { fill(rect, ".") }

    // MARK: Icons

    public func drawFolderIcon(in rect: CGRect) { SystemSevenIcon.folder.draw(in: rect) }
    public func drawOpenFolderIcon(in rect: CGRect) {
        IconBrush.dot(SystemSevenIcon.folderShape(isTiny: rect.width <= 16), in: rect, line: color("#"), fill: color("L"))
    }
    public func drawDots(in rect: CGRect, inside: (Int, Int) -> Bool) { IconBrush.dot(in: rect, line: color("#"), fill: color("L"), inside: inside) }
    public func drawDiskIcon(in rect: CGRect) { SystemSevenIcon.disk.draw(in: rect) }
    public func drawServerIcon(in rect: CGRect) { SystemSevenIcon.server.draw(in: rect) }
    public func drawComputerIcon(in rect: CGRect) { SystemSevenIcon.computer.draw(in: rect) }
    public func drawTrashIcon(in rect: CGRect, isFull: Bool) { (isFull ? SystemSevenIcon.fullTrash : .trash).draw(in: rect) }
    /// Only the slanted name marked an alias in System 7.
    public func drawAliasBadge(in rect: CGRect) {}

    // MARK: Pieces

    private func fill(_ rect: CGRect, _ letter: Character) {
        color(letter).setFill()
        rect.fill()
    }

    /// A picture with a letter for each point. Spaces are left alone.
    private func paint(_ rows: [String], at origin: CGPoint) {
        for (y, row) in rows.enumerated() {
            for (x, letter) in row.enumerated() where letter != " " {
                fill(CGRect(x: origin.x + CGFloat(x), y: origin.y + CGFloat(y), width: 1, height: 1), letter)
            }
        }
    }
}
