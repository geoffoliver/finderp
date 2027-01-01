import AppKit

/// Paints icons laid out on a square 32 units wide. Up to 32 points, each point
/// is one flat colour, as on an old screen. Larger icons are drawn smoothly.
@MainActor
final class IconBrush {
    typealias Color = SIMD4<Double>

    /// Colours along a line from one place to another.
    struct Shade {
        var from = CGPoint.zero, to = CGPoint(x: 1, y: 0)
        var stops: [(at: Double, color: Color)]

        static func flat(_ color: Color) -> Shade { Shade(stops: [(0, color), (1, color)]) }

        func color(at p: CGPoint) -> Color {
            let dx = to.x - from.x, dy = to.y - from.y
            let t = Double(((p.x - from.x) * dx + (p.y - from.y) * dy) / (dx * dx + dy * dy))
            guard let next = stops.firstIndex(where: { $0.at >= t }) else { return stops[stops.count - 1].color }
            guard next > 0 else { return stops[0].color }
            let a = stops[next - 1], b = stops[next]
            return a.color + (b.color - a.color) * ((t - a.at) / max(b.at - a.at, 0.0001))
        }
    }

    /// Points across, or nil when drawing smoothly.
    let grid: Int?
    private let context: CGContext
    private var pixels: [Color]

    static func paint(in rect: CGRect, _ draw: (IconBrush) -> Void) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        let brush = IconBrush(context, grid: rect.width <= 32 ? max(1, Int(rect.width)) : nil)
        if brush.grid == nil { context.scaleBy(x: rect.width / 32, y: rect.height / 32) }
        draw(brush)
        brush.finish()
    }

    /// Fills a shape with dots, one point wide at any size, and edges it with `line`.
    static func dot(_ shape: CGPath, in rect: CGRect, line: NSColor, fill: NSColor) {
        let size = Int(rect.width), unit = 32 / CGFloat(max(1, size))
        dot(in: rect, line: line, fill: fill) { shape.contains(CGPoint(x: (CGFloat($0) + 0.5) * unit, y: (CGFloat($1) + 0.5) * unit)) }
    }

    static func dot(in rect: CGRect, line: NSColor, fill: NSColor, inside: (Int, Int) -> Bool) {
        let size = Int(rect.width)
        for y in 0..<size {
            for x in 0..<size where inside(x, y) {
                let isEdge = !inside(x - 1, y) || !inside(x + 1, y) || !inside(x, y - 1) || !inside(x, y + 1)
                (isEdge || (x + 2 * (y % 2)) % 4 == 0 ? line : fill).setFill()
                CGRect(x: rect.minX + CGFloat(x), y: rect.minY + CGFloat(y), width: 1, height: 1).fill()
            }
        }
    }

    private init(_ context: CGContext, grid: Int?) {
        self.context = context
        self.grid = grid
        pixels = Array(repeating: .zero, count: (grid ?? 0) * (grid ?? 0))
    }

    var isSmooth: Bool { grid == nil }
    var isTiny: Bool { (grid ?? 32) <= 16 }

    static func grey(_ v: Double, _ alpha: Double = 1) -> Color { Color(v, v, v, alpha) }
    static func hex(_ v: Int) -> Color { Color(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255, 1) }

    static func shape(_ points: [(Double, Double)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }
    static func oval(_ x: Double, _ y: Double, _ width: Double, _ height: Double, lean: Double = 0) -> CGPath {
        var turn = CGAffineTransform(translationX: x + width / 2, y: y + height / 2).rotated(by: lean)
        return CGPath(ellipseIn: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), transform: &turn)
    }

    /// Fills a shape. The edge is inside it, one point wide in small icons.
    func fill(_ path: CGPath, _ shade: Shade, edge: Color? = nil, edgeWidth: Double = 0.9) {
        if let grid {
            let unit = 32 / Double(grid)
            func inside(_ x: Int, _ y: Int) -> Bool { path.contains(CGPoint(x: (Double(x) + 0.5) * unit, y: (Double(y) + 0.5) * unit)) }
            for y in 0..<grid {
                for x in 0..<grid where inside(x, y) {
                    let isEdge = edge != nil && !(inside(x - 1, y) && inside(x + 1, y) && inside(x, y - 1) && inside(x, y + 1))
                    put(isEdge ? edge! : shade.color(at: CGPoint(x: (Double(x) + 0.5) * unit, y: (Double(y) + 0.5) * unit)), x, y)
                }
            }
            return
        }
        context.saveGState()
        context.addPath(path)
        context.clip()
        let space = CGColorSpaceCreateDeviceRGB()
        if let gradient = CGGradient(colorsSpace: space, colors: shade.stops.map { cg($0.color) } as CFArray, locations: shade.stops.map { CGFloat($0.at) }) {
            context.drawLinearGradient(gradient, start: shade.from, end: shade.to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        if let edge {
            context.addPath(path)
            context.setStrokeColor(cg(edge))
            context.setLineWidth(edgeWidth * 2)
            context.setLineJoin(.round)
            context.strokePath()
        }
        context.restoreGState()
    }

    func line(_ points: [(Double, Double)], _ color: Color, width: Double = 0.9) {
        guard let grid else {
            context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            context.setStrokeColor(cg(color))
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return
        }
        let unit = 32 / Double(grid)
        var last: (Int, Int)?
        for (a, b) in zip(points, points.dropFirst()) {
            let steps = max(1, Int((max(abs(b.0 - a.0), abs(b.1 - a.1)) / unit).rounded()))
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let p = (Int(floor((a.0 + (b.0 - a.0) * t) / unit)), Int(floor((a.1 + (b.1 - a.1) * t) / unit)))
                if let last, last == p { continue }
                put(color, p.0, p.1)
                last = p
            }
        }
    }

    /// A shadow that fades towards its rim.
    func shadow(_ x: Double, _ y: Double, _ width: Double, _ height: Double, strength: Double) {
        let steps = 12
        if let grid {
            let unit = 32 / Double(grid)
            for py in 0..<grid {
                for px in 0..<grid {
                    let dx = ((Double(px) + 0.5) * unit - x) / width * 2, dy = ((Double(py) + 0.5) * unit - y) / height * 2
                    let reach = (dx * dx + dy * dy).squareRoot()
                    if reach < 1 { put(Self.grey(0, strength * min(1, (1 - reach) * 1.8)), px, py) }
                }
            }
            return
        }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        context.translateBy(x: x, y: y)
        context.scaleBy(x: width / 2, y: height / 2)
        let colors = (0...steps).map { cg(Self.grey(0, strength * min(1, (1 - Double($0) / Double(steps)) * 1.8))) }
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        }
        context.restoreGState()
    }

    private func put(_ color: Color, _ x: Int, _ y: Int) {
        guard let grid, (0..<grid).contains(x), (0..<grid).contains(y) else { return }
        let under = pixels[y * grid + x], alpha = color.w + under.w * (1 - color.w)
        guard alpha > 0 else { return }
        var mixed = (color * color.w + under * (under.w * (1 - color.w))) / alpha
        mixed.w = alpha
        pixels[y * grid + x] = mixed
    }

    private func finish() {
        guard let grid else { return }
        for y in 0..<grid {
            for x in 0..<grid where pixels[y * grid + x].w > 0 {
                context.setFillColor(cg(pixels[y * grid + x]))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }

    private func cg(_ c: Color) -> CGColor { CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [c.x, c.y, c.z, c.w])! }
}
