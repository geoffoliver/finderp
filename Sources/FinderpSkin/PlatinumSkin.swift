import AppKit

/// The look of Mac OS 8 and 9, drawn fresh. Colours and positions were measured
/// from a Mac OS 9 screen, and the tests hold them to it.
@MainActor
public final class PlatinumSkin: Skin {
    public let id = "platinum"
    public let name = "Platinum"
    public let metrics = SkinMetrics(titleBarHeight: 22, border: 6, boxSize: 13, boxInset: 4, scrollerWidth: 15, infoBarHeight: 21, headerHeight: 18, shadow: 1)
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
            rowSelection: NSColor(hex: 0xCCCCFF), rowSelectedText: NSColor(hex: 0x000000), line: NSColor(hex: 0x000000))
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

    public func drawInfoBar(in rect: CGRect, active: Bool, showsGrid: Bool) {
        let bar = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 1)
        fill(bar, active ? palette.window : blank)
        if active {
            bevel(bar, topLeft: light, bottomRight: track)
            corners(bar, inactiveFace)
        }
        fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1), active ? outline : inactiveOutline)
        guard showsGrid else { return }
        // Shows that icons keep to a grid.
        for i in 0..<4 {
            fill(CGRect(x: rect.minX + 4, y: rect.minY + 3 + CGFloat(i) * 4, width: 13, height: 1), track)
            fill(CGRect(x: rect.minX + 4 + CGFloat(i) * 4, y: rect.minY + 3, width: 1, height: 13), track)
        }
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

    public func drawHeaderCell(_ title: String, in rect: CGRect, sorted: Bool, ascending: Bool, font: ResolvedFont) {
        fill(rect, sorted ? track : inactiveFace)
        bevel(CGRect(x: rect.minX, y: rect.minY, width: rect.width - 1, height: rect.height - 1),
              topLeft: sorted ? NSColor(hex: 0xCCCCCC) : light, bottomRight: sorted ? dark : shade)
        fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1), outline)
        fill(CGRect(x: rect.maxX - 1, y: rect.minY, width: 1, height: rect.height), outline)
        guard !title.isEmpty else { return }
        let text = SkinText.attributed(title, font: font, color: palette.text)
        SkinText.drawLine(text, in: CGRect(x: rect.minX + 6, y: rect.minY, width: max(0, rect.width - (sorted ? 22 : 10)), height: rect.height - 1), font: font)
        if sorted, rect.width > 30 {
            drawTriangle(up: ascending, centre: CGPoint(x: rect.maxX - 10, y: floor(rect.midY)), color: outline)
        }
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

    /// A folder standing at an angle, its front facing left.
    public func drawFolderIcon(in rect: CGRect) {
        icon(in: rect) { path in
            let line = NSColor(hex: 0x333366)
            // A soft shadow falling to the right.
            for (reach, alpha) in [(7.0, 0.12), (6.0, 0.16), (4.8, 0.22), (3.4, 0.28)] {
                NSColor(deviceWhite: 0, alpha: alpha).setFill()
                path([(23, 31.5), (24, 20), (24 + reach * 0.6, 20.8), (24.5 + reach, 24), (24.2 + reach * 0.7, 27.5)]).fill()
            }
            // The back, with its tab, then the narrow side and the front.
            let back = path([(2.5, 5), (2.5, 0.5), (4.5, 0.5), (14, 4.5), (16, 4.3), (19, 4.8), (22, 6.5), (24.5, 10), (24.5, 30.5), (22.5, 31.5)])
            NSGradient(starting: accent, ending: accentDark)?.draw(in: back, angle: 60)
            line.setStroke()
            back.stroke()
            let side = path([(21.5, 12.5), (24.5, 11.5), (24.5, 30.5), (22.5, 31.5), (21.5, 31)])
            NSColor(hex: 0x555599).setFill()
            side.fill()
            side.stroke()
            let front = path([(0.5, 2.5), (1.5, 2.5), (21.5, 12), (21.5, 31), (0.5, 21.3)])
            NSGradient(starting: NSColor(hex: 0xCCCCFF), ending: NSColor(hex: 0x9999EE))?.draw(in: front, angle: 60)
            front.stroke()
            // Light catching the front's top edge.
            let shine = NSBezierPath()
            shine.move(to: CGPoint(x: 1.6, y: 3.8))
            shine.line(to: CGPoint(x: 20.5, y: 12.8))
            shine.line(to: CGPoint(x: 20.5, y: 14.5))
            NSColor(hex: 0xEEEEFF).setStroke()
            shine.lineWidth = 0.9
            shine.stroke()
        }
    }

    public func drawDiskIcon(in rect: CGRect) {
        icon(in: rect) { path in
            let body = path([(1, 10), (31, 10), (31, 21), (1, 21)])
            light.setFill()
            body.fill()
            outline.setStroke()
            body.lineWidth = 2
            body.stroke()
            fill(CGRect(x: 4, y: 16, width: 2, height: 2), outline)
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

    private func drawTriangle(up: Bool, centre: CGPoint, color: NSColor) {
        for i in 0..<4 {
            let n = CGFloat(i)
            fill(CGRect(x: centre.x - n, y: up ? centre.y - 2 + n : centre.y + 1 - n, width: 2 * n + 1, height: 1), color)
        }
    }
}
