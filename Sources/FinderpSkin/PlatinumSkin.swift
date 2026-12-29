import AppKit

/// The look of Mac OS 8 and 9, drawn fresh.
@MainActor
public final class PlatinumSkin: Skin {
    public let id = "platinum"
    public let name = "Platinum"
    public let metrics = SkinMetrics(titleBarHeight: 22, border: 6, boxSize: 13, boxInset: 4, scrollerWidth: 16, infoBarHeight: 20, headerHeight: 18)
    public let defaultFonts = SkinFonts(system: FontChoice(family: "Charcoal", size: 12), views: FontChoice(family: "Geneva", size: 10))
    public let palette: SkinPalette

    private let face = NSColor(hex: 0xCCCCCC), inactiveFace = NSColor(hex: 0xDDDDDD)
    private let light = NSColor(hex: 0xFFFFFF), shade = NSColor(hex: 0x999999), dark = NSColor(hex: 0x777777)
    private let outline = NSColor(hex: 0x000000), inactiveOutline = NSColor(hex: 0x777777)
    private let track = NSColor(hex: 0xAAAAAA), accent = NSColor(hex: 0x9999FF)
    private let accentLight = NSColor(hex: 0xCCCCFF), accentDark = NSColor(hex: 0x6666CC)

    public init() {
        palette = SkinPalette(
            window: NSColor(hex: 0xDDDDDD), content: NSColor(hex: 0xFFFFFF), text: NSColor(hex: 0x000000),
            inactiveText: NSColor(hex: 0x777777), selection: NSColor(hex: 0x000000), selectedText: NSColor(hex: 0xFFFFFF),
            rowSelection: NSColor(hex: 0xCCCCFF), rowSelectedText: NSColor(hex: 0x000000), line: NSColor(hex: 0x000000))
    }

    // MARK: Window

    public func drawFrame(_ rect: CGRect, active: Bool) {
        let edge = active ? outline : inactiveOutline
        fill(rect, active ? face : inactiveFace)
        stroke(rect, edge)
        bevel(rect.insetBy(dx: 1, dy: 1), topLeft: light, bottomRight: active ? shade : track)

        let title = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: metrics.titleBarHeight)
        if active {
            for i in 0..<6 {
                let y = title.minY + 5 + CGFloat(i) * 2
                fill(CGRect(x: rect.minX + 4, y: y, width: rect.width - 9, height: 1), light)
                fill(CGRect(x: rect.minX + 5, y: y + 1, width: rect.width - 9, height: 1), dark)
            }
        }
        guard rect.height > metrics.titleBarHeight + metrics.border else { return }
        let content = CGRect(x: rect.minX + metrics.border, y: title.maxY, width: rect.width - 2 * metrics.border,
                             height: rect.height - title.height - metrics.border)
        bevel(content.insetBy(dx: -2, dy: -2), topLeft: active ? shade : track, bottomRight: light)
        stroke(content.insetBy(dx: -1, dy: -1), edge)
    }

    public func drawTitle(_ title: String, in bar: CGRect, between: ClosedRange<CGFloat>, font: ResolvedFont, active: Bool) {
        let text = SkinText.attributed(title, font: font, color: active ? palette.text : palette.inactiveText, alignment: .center)
        let available = between.upperBound - between.lowerBound
        let width = min(ceil(text.size().width) + 14, available)
        guard width > 20 else { return }
        // Centred in the window unless the boxes are in the way.
        let x = max(between.lowerBound, min(floor(bar.midX - width / 2), between.upperBound - width))
        let area = CGRect(x: x, y: bar.minY + 3, width: width, height: bar.height - 6)
        fill(area, active ? face : inactiveFace)
        SkinText.drawLine(text, in: area.insetBy(dx: 6, dy: 0), font: font)
    }

    public func drawBox(_ box: TitleBarBox, in rect: CGRect, pressed: Bool) {
        fill(rect, face)
        bevel(rect, topLeft: shade, bottomRight: light)
        let inner = rect.insetBy(dx: 1, dy: 1)
        stroke(inner, NSColor(hex: 0x222222))
        let well = inner.insetBy(dx: 1, dy: 1)
        if pressed {
            fill(well, dark)
            bevel(well, topLeft: NSColor(hex: 0x555555), bottomRight: shade)
        } else {
            NSGradient(starting: shade, ending: light)?.draw(in: well, angle: 45)
            bevel(well, topLeft: light, bottomRight: dark)
        }
        let mark = NSColor(hex: 0x222222)
        switch box {
        case .close: break
        case .zoom:
            fill(CGRect(x: inner.minX, y: inner.minY + 6, width: 7, height: 1), mark)
            fill(CGRect(x: inner.minX + 6, y: inner.minY, width: 1, height: 7), mark)
        case .collapse:
            fill(CGRect(x: inner.minX, y: inner.minY + 4, width: inner.width, height: 1), mark)
            fill(CGRect(x: inner.minX, y: inner.minY + 6, width: inner.width, height: 1), mark)
        }
    }

    public func drawGrowBox(in rect: CGRect, active: Bool) {
        fill(rect, active ? face : inactiveFace)
        fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1), active ? outline : inactiveOutline)
        fill(CGRect(x: rect.minX, y: rect.minY, width: 1, height: rect.height), active ? outline : inactiveOutline)
        guard active else { return }
        // Diagonal ridges, stepped one point at a time.
        for line in 0..<3 {
            let length = 10 - line * 3
            for step in 0..<length {
                let x = rect.maxX - 3 - CGFloat(step), y = rect.maxY - 3 - CGFloat(length - 1 - step)
                fill(CGRect(x: x, y: y, width: 1, height: 1), dark)
                fill(CGRect(x: x - 1, y: y, width: 1, height: 1), light)
            }
        }
    }

    public func drawInfoBar(in rect: CGRect) {
        fill(rect, palette.window)
        bevel(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 1), topLeft: light, bottomRight: shade)
        fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1), outline)
    }

    // MARK: Scrolling

    public func drawScroller(track area: CGRect, knob: CGRect?, vertical: Bool) {
        let edge = vertical ? CGRect(x: area.minX, y: area.minY, width: 1, height: area.height)
            : CGRect(x: area.minX, y: area.minY, width: area.width, height: 1)
        guard let knob else {
            fill(area, NSColor(hex: 0xEEEEEE))
            fill(edge, outline)
            return
        }
        fill(area, track)
        let inner = vertical ? CGRect(x: area.minX + 1, y: area.minY, width: area.width - 1, height: area.height)
            : CGRect(x: area.minX, y: area.minY + 1, width: area.width, height: area.height - 1)
        bevel(inner, topLeft: dark, bottomRight: NSColor(hex: 0xBBBBBB))
        fill(edge, outline)

        let k = vertical ? CGRect(x: knob.minX, y: knob.minY, width: knob.width + 1, height: knob.height)
            : CGRect(x: knob.minX, y: knob.minY, width: knob.width, height: knob.height + 1)
        fill(k, accent)
        stroke(k, outline)
        bevel(k.insetBy(dx: 1, dy: 1), topLeft: accentLight, bottomRight: accentDark)
        guard (vertical ? k.height : k.width) >= 16 else { return }
        for i in 0..<4 {
            let offset = CGFloat(i * 2 - 4)
            if vertical {
                let y = floor(k.midY) + offset
                fill(CGRect(x: k.minX + 5, y: y, width: 6, height: 1), accentLight)
                fill(CGRect(x: k.minX + 6, y: y + 1, width: 6, height: 1), accentDark)
            } else {
                let x = floor(k.midX) + offset
                fill(CGRect(x: x, y: k.minY + 5, width: 1, height: 6), accentLight)
                fill(CGRect(x: x + 1, y: k.minY + 6, width: 1, height: 6), accentDark)
            }
        }
    }

    public func drawScrollArrow(_ direction: ScrollArrow, in rect: CGRect, pressed: Bool, enabled: Bool) {
        let vertical = direction == .up || direction == .down
        // Overlaps the window's own line on the far side.
        let r = vertical ? CGRect(x: rect.minX, y: rect.minY, width: rect.width + 1, height: rect.height)
            : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 1)
        fill(r, pressed ? shade : enabled ? inactiveFace : NSColor(hex: 0xEEEEEE))
        stroke(r, outline)
        if enabled { bevel(r.insetBy(dx: 1, dy: 1), topLeft: pressed ? dark : light, bottomRight: pressed ? track : shade) }
        drawTriangle(direction, centre: CGPoint(x: floor(r.midX), y: floor(r.midY)), color: enabled ? outline : shade)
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
            drawTriangle(ascending ? .up : .down, centre: CGPoint(x: rect.maxX - 10, y: floor(rect.midY)), color: outline)
        }
    }

    public func drawFolderIcon(in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 32, y: rect.height / 32)

        func path(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
            let p = NSBezierPath()
            for (i, q) in points.enumerated() { i == 0 ? p.move(to: CGPoint(x: q.0, y: q.1)) : p.line(to: CGPoint(x: q.0, y: q.1)) }
            p.close()
            return p
        }
        // Shadow, then a body with its tab at the top left.
        NSColor(deviceWhite: 0, alpha: 0.25).setFill()
        path([(3, 9), (31, 9), (31, 28), (3, 28)]).fill()
        let body = path([(1.5, 8.5), (3.5, 5.5), (12.5, 5.5), (14.5, 8.5), (29.5, 8.5), (29.5, 26.5), (1.5, 26.5)])
        NSGradient(starting: NSColor(hex: 0xDDDDFF), ending: NSColor(hex: 0x9999EE))?.draw(in: body, angle: 45)
        NSColor(hex: 0x333366).setStroke()
        body.lineWidth = 1
        body.stroke()
        fill(CGRect(x: 2, y: 11, width: 27, height: 1), accentDark)
        fill(CGRect(x: 2, y: 12, width: 27, height: 1), light)
        fill(CGRect(x: 2, y: 13, width: 1, height: 13), light)
        fill(CGRect(x: 28, y: 13, width: 1, height: 13), accentDark)
        fill(CGRect(x: 3, y: 25, width: 26, height: 1), accentDark)
    }

    public func drawAliasBadge(in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 32, y: rect.height / 32)
        let box = CGRect(x: 0, y: 19, width: 12, height: 12)
        fill(box, light)
        stroke(box, outline)
        // An arrow that rises from the left and points right.
        fill(CGRect(x: 3, y: 24, width: 2, height: 5), outline)
        fill(CGRect(x: 3, y: 24, width: 4, height: 2), outline)
        for i in 0..<3 { fill(CGRect(x: 7 + CGFloat(i), y: 22 + CGFloat(i), width: 1, height: 6 - 2 * CGFloat(i)), outline) }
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

    private func drawTriangle(_ direction: ScrollArrow, centre: CGPoint, color: NSColor) {
        for i in 0..<4 {
            let n = CGFloat(i), length = 2 * n + 1
            let rect = switch direction {
            case .up: CGRect(x: centre.x - n, y: centre.y - 2 + n, width: length, height: 1)
            case .down: CGRect(x: centre.x - n, y: centre.y + 1 - n, width: length, height: 1)
            case .left: CGRect(x: centre.x - 2 + n, y: centre.y - n, width: 1, height: length)
            case .right: CGRect(x: centre.x + 1 - n, y: centre.y - n, width: 1, height: length)
            }
            fill(rect, color)
        }
    }
}
