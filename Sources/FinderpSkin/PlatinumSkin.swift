import AppKit

/// The look of Mac OS 8 and 9, drawn fresh. Colours and positions were measured
/// from a Mac OS 9 screen, and the tests hold them to it.
@MainActor
public final class PlatinumSkin: Skin {
    public let id = "platinum"
    public let name = "Platinum"
    public let metrics = SkinMetrics(titleBarHeight: 22, border: 6, boxSize: 13, boxInset: 4, scrollerWidth: 15, infoBarHeight: 21, headerHeight: 21, shadow: 1, growReach: 4,
                                     list: ListMetrics(triangle: 4, icon: 22, text: 42, headingIndent: 43, rowHeight: 19, rowLine: 1),
                                     popUp: PopUpMetrics(tabHeight: 19, tabInset: 2, top: 25, border: 4, bottom: 1))
    public let boxes: [TitleBarBox] = [.close, .collapse, .zoom]
    public let hasSortButton = true
    public let defaultFonts = SkinFonts(system: FontChoice(family: "Charcoal", size: 12, smooth: false), views: FontChoice(family: "Geneva", size: 10, smooth: false))
    public let palette: SkinPalette

    private let face = NSColor(hex: 0xCCCCCC), inactiveFace = NSColor(hex: 0xDDDDDD)
    private let light = NSColor(hex: 0xFFFFFF), shade = NSColor(hex: 0x999999), dark = NSColor(hex: 0x777777)
    private let outline = NSColor(hex: 0x000000), inactiveOutline = NSColor(hex: 0x555555)
    private let track = NSColor(hex: 0xAAAAAA), accent = NSColor(hex: 0x9999FF)
    private let blank = NSColor(hex: 0xEEEEEE), boxLine = NSColor(hex: 0x222222), boxEdge = NSColor(hex: 0x888888)
    private let accentLight = NSColor(hex: 0xCCCCFF), accentDark = NSColor(hex: 0x6666CC)

    public init() {
        palette = SkinPalette(
            window: NSColor(hex: 0xDDDDDD), content: NSColor(hex: 0xFFFFFF), text: NSColor(hex: 0x000000),
            inactiveText: NSColor(hex: 0x777777), selection: NSColor(hex: 0x000000), selectedText: NSColor(hex: 0xFFFFFF),
            line: NSColor(hex: 0x000000),
            list: NSColor(hex: 0xEEEEEE), listSorted: NSColor(hex: 0xDDDDDD), listLine: NSColor(hex: 0xFFFFFF))
    }

    // MARK: Window

    public func drawFrame(_ r: CGRect, active: Bool) {
        let edge = active ? outline : inactiveOutline
        // The shadow starts two points along each side.
        fill(CGRect(x: r.maxX, y: r.minY + 2, width: 1, height: r.height - 1), edge)
        fill(CGRect(x: r.minX + 2, y: r.maxY, width: r.width - 1, height: 1), edge)
        fill(r, active ? face : inactiveFace)
        stroke(r, edge)
        if active {
            let inner = r.insetBy(dx: 1, dy: 1)
            bevel(inner, topLeft: light, bottomRight: shade)
            corners(inner, face)
        }
        guard r.height > metrics.titleBarHeight + metrics.border else { return }
        let well = CGRect(x: r.minX + metrics.border - 1, y: r.minY + metrics.titleBarHeight - 1, width: r.width - 2 * metrics.border + 2,
                          height: r.height - metrics.titleBarHeight - metrics.border + 2)
        if active {
            let around = well.insetBy(dx: -1, dy: -1)
            bevel(around, topLeft: shade, bottomRight: light)
            corners(around, face)
        }
        stroke(well, edge)
    }

    public func titleLayout(_ title: String, hasIcon: Bool, in bar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont) -> TitleLayout {
        let gap: CGFloat = 4, icon: CGFloat = hasIcon ? 20 : 0
        let available = max(0, ridges.upperBound - ridges.lowerBound - 2 * gap)
        let text = SkinText.width(SkinText.attributed(title, font: font, color: palette.text), font: font)
        let width = min(icon + text, available)
        // Centred in the window unless the boxes are in the way.
        let x = max(ridges.lowerBound + gap, min(floor(bar.midX - width / 2), ridges.upperBound - gap - width))
        return TitleLayout(icon: hasIcon ? CGRect(x: x, y: bar.minY + 3, width: 16, height: 16) : nil,
                           text: CGRect(x: x + icon, y: bar.minY, width: max(0, width - icon), height: bar.height),
                           clear: CGRect(x: x - gap, y: bar.minY, width: width + 2 * gap, height: bar.height))
    }

    public func drawTitle(_ title: String, icon: NSImage?, in bar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont, active: Bool) {
        let layout = titleLayout(title, hasIcon: icon != nil, in: bar, ridges: ridges, font: font)
        if active {
            for (start, end) in [(ridges.lowerBound, layout.clear.minX), (layout.clear.maxX, ridges.upperBound)] where end - start > 4 {
                for i in 0..<6 {
                    let y = bar.minY + 4 + CGFloat(i) * 2
                    fill(CGRect(x: start, y: y, width: end - start - 1, height: 1), light)
                    fill(CGRect(x: start + 1, y: y + 1, width: end - start - 1, height: 1), dark)
                }
            }
        }
        if let icon, let rect = layout.icon {
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: active ? 1 : 0.5, respectFlipped: true, hints: nil)
        }
        SkinText.drawLine(SkinText.attributed(title, font: font, color: active ? palette.text : palette.inactiveText), in: layout.text, font: font)
    }

    public func drawBox(_ box: TitleBarBox, in rect: CGRect, pressed: Bool) {
        fill(rect, face)
        bevel(rect, topLeft: boxEdge, bottomRight: light)
        corners(rect, face)
        let inner = rect.insetBy(dx: 1, dy: 1)
        stroke(inner, boxLine)
        let well = inner.insetBy(dx: 1, dy: 1)
        bevel(well, topLeft: pressed ? NSColor(hex: 0x555555) : face, bottomRight: pressed ? shade : boxEdge)
        corners(well, pressed ? boxEdge : face)
        if !pressed { fill(CGRect(x: well.minX, y: well.minY, width: 1, height: 1), light) }
        // A diagonal ramp in seven steps, reversed while pressed.
        let steps: [UInt32] = [0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        for y in 0..<7 {
            for x in 0..<7 {
                let v = pressed ? steps[(12 - x - y) / 2] - 0x33 : steps[(x + y) / 2]
                fill(CGRect(x: well.minX + 1 + CGFloat(x), y: well.minY + 1 + CGFloat(y), width: 1, height: 1), NSColor(hex: v * 0x10101))
            }
        }
        switch box {
        case .close: break
        case .zoom:
            fill(CGRect(x: rect.minX + 1, y: rect.minY + 7, width: 7, height: 1), boxLine)
            fill(CGRect(x: rect.minX + 7, y: rect.minY + 1, width: 1, height: 7), boxLine)
        case .collapse:
            fill(CGRect(x: rect.minX + 1, y: rect.minY + 5, width: 11, height: 1), boxLine)
            fill(CGRect(x: rect.minX + 1, y: rect.minY + 7, width: 11, height: 1), boxLine)
        }
    }

    public func drawGrowBox(in rect: CGRect, active: Bool) {
        let edge = active ? outline : inactiveOutline, bar = metrics.scrollerWidth
        fill(rect, active ? face : inactiveFace)
        // The window's inner edge steps in around the box.
        fill(CGRect(x: rect.minX, y: rect.minY, width: bar + 1, height: 1), edge)
        fill(CGRect(x: rect.minX, y: rect.minY, width: 1, height: bar + 1), edge)
        guard active else { return }
        fill(CGRect(x: rect.minX + bar + 1, y: rect.minY, width: 1, height: 2), light)
        fill(CGRect(x: rect.minX + 1, y: rect.minY + 1, width: bar + 1, height: 1), light)
        fill(CGRect(x: rect.minX + 1, y: rect.minY + 1, width: 1, height: bar + 1), light)
        fill(CGRect(x: rect.minX, y: rect.minY + bar + 1, width: 2, height: 1), light)
        // Four diagonal ridges, each a light line with a dark one below it.
        let ridges = ["     ww    ", "    w d    ", "   w d ww  ", "  w d w d  ", " w d w d ww", "w d w d w d", "ad w d w d ", "  w d w d  ", "  ad w d   ", "    w d    ", "    ad     "]
        for (y, row) in ridges.enumerated() {
            for (x, mark) in row.enumerated() where mark != " " {
                fill(CGRect(x: rect.minX + 4 + CGFloat(x), y: rect.minY + 4 + CGFloat(y), width: 1, height: 1), mark == "w" ? light : mark == "a" ? track : dark)
            }
        }
    }

    public func drawInfoBar(in rect: CGRect, active: Bool, showsGrid: Bool, isPopUp: Bool) {
        let bar = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 1)
        fill(bar, active ? palette.window : blank)
        if active {
            bevel(bar, topLeft: light, bottomRight: track)
            corners(bar, inactiveFace)
        }
        fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1), active ? outline : inactiveOutline)
        if isPopUp, active { drawGrips(in: rect) { $0 == 11 ? inactiveOutline : $0 % 4 == 3 ? dark : $0 % 4 == 1 ? light : nil } }
        guard showsGrid else { return }
        let rect = isPopUp ? rect.offsetBy(dx: 18, dy: 0) : rect
        // Shows that icons keep to a grid.
        for i in 0..<4 {
            fill(CGRect(x: rect.minX + 4, y: rect.minY + 3 + CGFloat(i) * 4, width: 13, height: 1), track)
            fill(CGRect(x: rect.minX + 4 + CGFloat(i) * 4, y: rect.minY + 3, width: 1, height: 13), track)
        }
    }

    public func drawStripText(_ text: StripText, in rect: CGRect, buttons: CGFloat, font: ResolvedFont, active: Bool) {
        let line = text.note ?? ([text.status] + [text.available].compactMap { $0 }).joined(separator: ", ")
        // Equal room on both sides keeps it centred beside the grid mark and buttons.
        SkinText.drawLine(SkinText.attributed(line, font: font, color: active ? palette.text : palette.inactiveText, alignment: .center),
                          in: rect.insetBy(dx: max(20, buttons), dy: 0), font: font)
    }

    /// Mac OS 9 had no such buttons. The arrows are those of its scroll bars.
    public func drawTravelButton(in rect: CGRect, forward: Bool, enabled: Bool, pressed: Bool) {
        if pressed {
            fill(rect, shade)
            bevel(rect, topLeft: dark, bottomRight: track)
            corners(rect, shade)
        }
        let x = floor(rect.midX) - 2, middle = floor(rect.midY)
        for i in 0..<4 {
            let half = CGFloat(forward ? 4 - i : i + 1)
            fill(CGRect(x: x + CGFloat(i), y: middle - half, width: 1, height: 2 * half), enabled ? outline : track)
        }
    }

    // MARK: Pop-up windows

    /// Diagonal lines, two points from the ends of the bar.
    private func drawGrips(in bar: CGRect, _ color: (Int) -> NSColor?) {
        for y in 0..<12 {
            for x in 0..<(12 - y) {
                guard let color = color(x + y) else { continue }
                for left in [bar.minX + 2 + CGFloat(x), bar.maxX - 3 - CGFloat(x)] { fill(CGRect(x: left, y: bar.minY + 2 + CGFloat(y), width: 1, height: 1), color) }
            }
        }
    }

    public func popUpTabWidth(_ title: String, hasIcon: Bool, font: ResolvedFont) -> CGFloat {
        (hasIcon ? 26 : 15) + SkinText.width(SkinText.attributed(title, font: font, color: palette.text), font: font) + 15
    }

    public func drawPopUp(tab t: CGRect, body: CGRect?, active: Bool) {
        let edge = active ? outline : inactiveOutline, face = active ? face : inactiveFace, shadow = NSColor(hex: active ? 0x444444 : 0x777777)
        if let b = body {
            fill(CGRect(x: b.maxX, y: b.minY + 2, width: 1, height: b.height - 2), shadow)
            fill(b, face)
            let well = CGRect(x: b.minX + metrics.popUp.border - 1, y: b.minY + metrics.popUp.top - metrics.popUp.tabHeight - 1,
                              width: b.width - 2 * metrics.popUp.border + 2, height: b.height)
            if active {
                fill(CGRect(x: b.minX + 1, y: b.minY + 1, width: b.width - 3, height: 1), light)
                fill(CGRect(x: b.minX + 1, y: b.minY + 1, width: 1, height: b.height), light)
                fill(CGRect(x: b.minX + 2, y: well.minY - 1, width: b.width - 5, height: 1), track)
                fill(CGRect(x: b.minX + 2, y: well.minY - 1, width: 1, height: b.height), track)
                fill(CGRect(x: well.maxX, y: well.minY, width: 1, height: b.height), blank)
                fill(CGRect(x: b.maxX - 2, y: b.minY + 2, width: 1, height: b.height), shade)
            }
            fill(CGRect(x: well.minX, y: well.minY, width: 1, height: b.maxY - well.minY), edge)
            fill(CGRect(x: well.maxX - 1, y: well.minY, width: 1, height: b.maxY - well.minY), edge)
            fill(CGRect(x: well.minX, y: well.minY, width: well.width, height: 1), edge)
            fill(CGRect(x: b.minX, y: b.minY, width: b.width, height: 1), edge)
            fill(CGRect(x: b.minX, y: b.minY, width: 1, height: b.height), edge)
            fill(CGRect(x: b.maxX - 1, y: b.minY, width: 1, height: b.height), edge)
            fill(CGRect(x: b.minX, y: b.maxY - 1, width: b.width, height: 1), edge)
        }
        let right = t.maxX - 1
        fill(CGRect(x: t.maxX, y: t.minY + 4, width: 1, height: t.height - 4), shadow)
        // The top corners are cut off.
        fill(CGRect(x: t.minX + 2, y: t.minY, width: t.width - 4, height: 1), edge)
        fill(CGRect(x: t.minX + 1, y: t.minY + 1, width: t.width - 2, height: 1), edge)
        fill(CGRect(x: t.minX, y: t.minY + 2, width: t.width, height: t.height - 2), edge)
        fill(CGRect(x: t.minX + 1, y: t.minY + 2, width: t.width - 2, height: t.height - 2), face)
        fill(CGRect(x: t.minX + 2, y: t.minY + 1, width: t.width - 4, height: 1), active ? light : face)
        if active {
            fill(CGRect(x: t.minX + 1, y: t.minY + 2, width: 1, height: t.height - 2), light)
            fill(CGRect(x: t.minX + 2, y: t.minY + 2, width: 1, height: 1), light)
            fill(CGRect(x: right - 1, y: t.minY + 2, width: 1, height: t.height - 2), shade)
        }
        // The window's top line is lighter where the tab joins it.
        guard let b = body else { return }
        fill(CGRect(x: t.minX + 1, y: b.minY, width: t.width - 2, height: 1), active ? shade : face)
        if active { fill(CGRect(x: t.minX + 1, y: b.minY, width: 1, height: 1), face) }
    }

    public func drawPopUpTitle(_ title: String, icon: NSImage?, in tab: CGRect, font: ResolvedFont, active: Bool, isTarget: Bool) {
        if let icon, let context = NSGraphicsContext.current?.cgContext {
            let place = CGRect(x: tab.minX + 7, y: tab.minY + 3, width: 16, height: 16)
            context.beginTransparencyLayer(in: place, auxiliaryInfo: nil)
            icon.draw(in: place, from: .zero, operation: .sourceOver, fraction: active ? 1 : 0.5, respectFlipped: true, hints: nil)
            if isTarget {
                NSColor(deviceWhite: 0, alpha: 0.5).setFill()
                place.fill(using: .sourceAtop)
            }
            context.endTransparencyLayer()
        }
        let x = tab.minX + (icon == nil ? 15 : 26)
        SkinText.drawLine(SkinText.attributed(title, font: font, color: active ? palette.text : palette.inactiveText),
                          in: CGRect(x: x, y: tab.minY, width: max(0, tab.maxX - 15 - x), height: tab.height), font: font)
    }

    public func drawPopUpCorner(in r: CGRect, active: Bool) {
        fill(r, active ? outline : inactiveOutline)
        let inside = CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 1, height: r.height - 1)
        fill(inside, active ? face : inactiveFace)
        guard active else { return }
        bevel(inside, topLeft: light, bottomRight: shade)
        corners(inside, face)
    }

    // MARK: Scrolling

    public func drawScroller(_ scroller: ScrollerState, in rect: CGRect, vertical: Bool, active: Bool) {
        // Described as if vertical. A horizontal bar swaps the two directions.
        func paint(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            guard w > 0, h > 0 else { return }
            fill(vertical ? CGRect(x: rect.minX + x, y: rect.minY + y, width: w, height: h)
                : CGRect(x: rect.minX + y, y: rect.minY + x, width: h, height: w), color)
        }
        let length = vertical ? rect.height : rect.width, breadth = (vertical ? rect.width : rect.height) - 1
        let arrow = ScrollerState.arrowLength, end = max(0, length - 2 * arrow)
        let on = scroller.knob != nil
        paint(0, 0, breadth + 1, length, active && on ? track : blank)
        defer { paint(0, 0, 1, length, active ? outline : inactiveOutline) }
        guard active else { return }

        if let knob = scroller.knob {
            for (from, to) in [(0, knob.lowerBound - 1), (knob.upperBound + 1, end)] where to > from {
                let size = to - from
                paint(breadth - 1, from, 1, size, NSColor(hex: 0xBBBBBB))
                paint(2, from + 1, breadth - 3, min(1, size - 1), boxEdge)
                paint(2, from + 1, 1, size - 1, boxEdge)
                paint(1, from, breadth - 1, 1, dark)
                paint(1, from, 1, size, dark)
                paint(breadth, from, 1, size, face)
            }
            let k = knob.lowerBound, size = knob.upperBound - k
            if k > 0 { paint(1, k - 1, breadth, 1, outline) }
            if knob.upperBound < end { paint(1, knob.upperBound, breadth, 1, outline) }
            paint(1, k, breadth, size, accent)
            paint(1, k, breadth - 1, 1, accentLight)
            paint(1, k, 1, size - 1, accentLight)
            paint(1, k, 1, 1, blank)
            paint(2, k + size - 1, breadth - 1, 1, accentDark)
            paint(breadth, k + 1, 1, size - 1, accentDark)
            if size >= 16 {
                let first = k + floor((size - 8) / 2)
                for i in 0..<4 {
                    let y = first + CGFloat(i) * 2
                    paint(4, y, 7, 1, accentLight)
                    paint(4, y, 1, 1, blank)
                    paint(5, y + 1, 7, 1, NSColor(hex: 0x333399))
                }
            }
        }

        for (which, start) in [(ScrollerState.Arrow.back, length - 2 * arrow), (.forward, length - arrow)] where start >= 0 {
            paint(1, start, breadth, 1, on ? outline : which == .back ? inactiveOutline : boxEdge)
            let top = start + 1, size = arrow - 1, pressed = on && scroller.pressed == which
            if on {
                paint(1, top, breadth, size, pressed ? shade : inactiveFace)
                paint(1, top, breadth, 1, pressed ? dark : light)
                paint(1, top, 1, size, pressed ? dark : light)
                paint(1, top + size - 1, breadth, 1, pressed ? track : NSColor(hex: 0xBBBBBB))
                paint(breadth, top, 1, size, pressed ? track : NSColor(hex: 0xBBBBBB))
                paint(breadth, top, 1, 1, pressed ? shade : inactiveFace)
                paint(1, top + size - 1, 1, 1, pressed ? shade : inactiveFace)
            }
            for i in 0..<4 {
                let half = CGFloat(which == .back ? i + 1 : 4 - i)
                paint(8 - half, top + 5 + CGFloat(i), 2 * half, 1, on ? outline : boxEdge)
            }
        }
    }

    // MARK: Lists and icons

    public func drawHeading(_ title: String, in r: CGRect, sorted: Bool, alignment: NSTextAlignment, indent: CGFloat, font: ResolvedFont) {
        guard r.width >= 4, r.height >= 4 else { return }
        func grey(_ level: UInt32) -> NSColor { NSColor(hex: level * 0x111111) }
        func dot(_ x: CGFloat, _ y: CGFloat, _ level: UInt32) { fill(CGRect(x: x, y: y, width: 1, height: 1), grey(level)) }
        let edges: [UInt32] = sorted ? [0x1, 0x5, 0x8, 0xA, 0x4] : [0x6, 0xF, 0xC, 0x8, 0x3]
        fill(r, grey(edges[2]))
        // The outer line, then a bevel inside it. A sorted heading is pressed in.
        bevel(r, topLeft: grey(edges[0]), bottomRight: grey(edges[4]))
        bevel(r.insetBy(dx: 1, dy: 1), topLeft: grey(edges[1]), bottomRight: grey(edges[3]))
        let right = r.maxX - 1, bottom = r.maxY - 1
        dot(right, r.minY, sorted ? 0x2 : 0x5)
        dot(r.minX, bottom, sorted ? 0x2 : 0x5)
        dot(right - 1, r.minY + 1, sorted ? 0x7 : 0xC)
        dot(r.minX + 1, bottom - 1, sorted ? 0x7 : 0xC)
        guard !title.isEmpty else { return }
        let text = SkinText.attributed(title, font: font, color: palette.text, alignment: alignment)
        SkinText.drawLine(text, in: CGRect(x: r.minX + indent, y: r.minY, width: max(0, r.width - indent - 5), height: r.height), font: font)
    }

    public func drawSortButton(in r: CGRect, ascending: Bool, pressed: Bool) {
        func grey(_ level: UInt32) -> NSColor { NSColor(hex: level * 0x111111) }
        fill(r, grey(pressed ? 0x8 : 0xC))
        let face = CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 1, height: r.height - 2)
        bevel(face, topLeft: grey(pressed ? 0x5 : 0xF), bottomRight: grey(pressed ? 0xA : 0x8))
        corners(face, grey(pressed ? 0x7 : 0xC))
        fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1), grey(0x6))
        fill(CGRect(x: r.minX, y: r.minY, width: 1, height: r.height - 1), grey(0x6))
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), grey(0x5))
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: 1, height: 1), outline)
        // Four bars, each with a soft line below it except the longest.
        let bars: [[UInt32]] = [[0x4, 0x5], [0x4, 0x2, 0x2, 0x0], [0x4, 0x2, 0x1, 0x1, 0x1, 0x0], [0x4, 0x2, 0x1, 0x1, 0x1, 0x1, 0x1, 0x0]]
        for (i, bar) in (ascending ? bars : bars.reversed()).enumerated() {
            let x = r.minX + 8 - CGFloat(bar.count / 2), y = r.minY + 6 + CGFloat(i) * 2
            for (j, level) in bar.enumerated() { fill(CGRect(x: x + CGFloat(j), y: y, width: 1, height: 1), grey(level)) }
            if i < 3, !pressed { fill(CGRect(x: x, y: y + 1, width: CGFloat(bar.count), height: 1), grey(0xB)) }
        }
    }

    public func drawTriangle(in rect: CGRect, expanded: Bool) {
        // k outline, l light edge, a middle, d dark edge, s and t shadow.
        let shut = ["k", "kk", "klk", "klak", "klaak", "klaadk", "kladkst", "kldkst", "kakst", "kkst", "kst", "t"].map { "    " + $0 }
        let open = ["", "", "", "", "kkkkkkkkkkk", " kllllllakst", "  kaaaadkst", "   kaadkst", "    kdkst", "     kst", "      t"]
        let colors: [Character: NSColor] = ["k": outline, "l": accentLight, "a": accent, "d": accentDark, "s": boxEdge, "t": NSColor(hex: 0xBBBBBB)]
        for (y, row) in (expanded ? open : shut).enumerated() {
            for (x, mark) in row.enumerated() {
                if let color = colors[mark] { fill(CGRect(x: rect.minX + CGFloat(x), y: rect.minY + CGFloat(y), width: 1, height: 1), color) }
            }
        }
    }

    public func drawListBackground(in rect: CGRect, sorted: Range<CGFloat>?, rowLine: CGFloat?) {
        fill(rect, palette.list)
        if let sorted {
            fill(rect.intersection(CGRect(x: sorted.lowerBound, y: rect.minY, width: sorted.upperBound - sorted.lowerBound, height: rect.height)), palette.listSorted)
        }
        if let rowLine { fill(CGRect(x: rect.minX, y: rowLine, width: rect.width, height: 1), palette.listLine) }
    }

    /// Draws in a 32 by 32 space stretched over `rect`.
    private func icon(in rect: CGRect, _ draw: (_ path: ([(CGFloat, CGFloat)]) -> NSBezierPath) -> Void) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 32, y: rect.height / 32)
        draw { points in
            let p = NSBezierPath()
            for (i, q) in points.enumerated() { i == 0 ? p.move(to: CGPoint(x: q.0, y: q.1)) : p.line(to: CGPoint(x: q.0, y: q.1)) }
            p.close()
            p.lineJoinStyle = .round
            return p
        }
        context.restoreGState()
    }

    public func drawFolderIcon(in rect: CGRect) { PlatinumIcon.folder.draw(in: rect) }
    public func drawDiskIcon(in rect: CGRect) { PlatinumIcon.disk.draw(in: rect) }
    public func drawServerIcon(in rect: CGRect) { PlatinumIcon.server.draw(in: rect) }
    public func drawTrashIcon(in rect: CGRect, isFull: Bool) { (isFull ? PlatinumIcon.fullTrash : .trash).draw(in: rect) }

    /// The outline of the folder and its shadow, filled with dots. Lines and dots
    /// are a point wide at any size, so `rect` must be the size it is seen at.
    public func drawOpenFolderIcon(in rect: CGRect) {
        let outer: [(CGFloat, CGFloat)] = [
            (0, 2), (2, 2), (2, 0), (5.5, 0), (14, 4.2), (18, 4), (22, 5.8), (25, 9), (25, 20.5),
            (28, 21), (31, 24.5), (30.5, 28), (27.5, 30.5), (26.5, 32), (21, 32), (0, 21.8),
        ]
        IconBrush.dot(IconBrush.shape(outer.map { (Double($0.0), Double($0.1)) }), in: rect, line: outline, fill: accentLight)
    }
    public func drawDots(in rect: CGRect, inside: (Int, Int) -> Bool) { IconBrush.dot(in: rect, line: outline, fill: accentLight, inside: inside) }

    /// A small all-in-one Mac, in blocks one point wide in a 16 point icon.
    public func drawComputerIcon(in rect: CGRect) {
        icon(in: rect) { _ in
            @MainActor func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) { fill(CGRect(x: x * 2, y: y * 2, width: w * 2, height: h * 2), color) }
            block(3, 1, 10, 13, outline)
            block(2, 2, 12, 11, outline)
            block(3, 2, 10, 11, inactiveFace)
            block(3, 2, 9, 1, light)
            block(3, 2, 1, 10, light)
            block(12, 3, 1, 10, shade)
            block(4, 4, 8, 5, outline)
            block(5, 4, 6, 5, accentLight)
            block(8, 11, 3, 1, outline)
            block(3, 14, 10, 1, outline)
        }
    }

    public func drawAliasBadge(in rect: CGRect) {
        icon(in: rect) { path in
            // A small arrow pointing up and to the right.
            outline.setFill()
            path([(3, 25), (8, 25), (8, 30), (6.6, 28.6), (3.4, 31.8), (1.2, 31.8), (1.2, 30.6), (4.6, 26.6)]).fill()
        }
    }

    // MARK: Pieces

    private func fill(_ rect: CGRect, _ color: NSColor) {
        color.setFill()
        rect.fill()
    }

    /// A one-point line just inside the rectangle.
    private func stroke(_ rect: CGRect, _ color: NSColor) {
        bevel(rect, topLeft: color, bottomRight: color)
    }

    private func bevel(_ r: CGRect, topLeft: NSColor, bottomRight: NSColor) {
        guard r.width >= 1, r.height >= 1 else { return }
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), bottomRight)
        fill(CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height), bottomRight)
        fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1), topLeft)
        fill(CGRect(x: r.minX, y: r.minY, width: 1, height: r.height), topLeft)
    }

    /// The two corners where a bevel's light and dark sides meet.
    private func corners(_ r: CGRect, _ color: NSColor) {
        fill(CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: 1), color)
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: 1, height: 1), color)
    }
}
