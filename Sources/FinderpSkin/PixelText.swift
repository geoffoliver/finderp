import AppKit
import CoreText

/// Text made of whole points, like the bitmap fonts of Mac OS 9. The outline
/// fonts give nearly the same letter shapes when drawn small without smoothing.
/// As in Mac OS 9, sizes from 12 up can have grey edges.
@MainActor
enum PixelText {
    struct Raster {
        let width: Int
        /// Rectangles measured from the top left, grouped by how solid they are.
        let runs: [(alpha: CGFloat, rects: [CGRect])]
    }

    private final class Box { let raster: Raster?; init(_ r: Raster?) { raster = r } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 3000; return c }()

    /// What an original bitmap font has that its outline font lacks.
    struct Original {
        /// Where they differ from the outline font's rounded widths.
        var widths: [Character: Int] = [:]
        var ascent: CGFloat?, descent: CGFloat?
        /// Points to add to a letter and to take away, from where it starts on the baseline.
        var added: [Character: [(x: Int, y: Int)]] = [:], removed: [Character: [(x: Int, y: Int)]] = [:]
    }

    static func original(_ font: NSFont) -> Original? {
        switch (font.familyName, font.pointSize) {
        case ("Geneva", 9): Original(widths: geneva9, ascent: 10, descent: 2,
                                      added: ["i": [(0, -5)], "j": [(1, -5)], "l": [(0, -7)], "y": [(0, -3), (0, -2), (1, -1), (3, -5), (3, -4), (3, -1), (3, 0), (2, 1)]],
                                      removed: ["y": [(1, -3), (1, -2), (4, -5), (4, -4), (2, 0), (0, 1)]])
        case ("Geneva", 10): Original(widths: geneva10)
        case ("Chicago", 12): Original(ascent: 12, descent: 3)
        default: nil
        }
    }

    /// Measured from 60 lines of text on a Mac OS 7.6 screen. J, Q, V and q were not there.
    private static let geneva9: [Character: Int] = [
        "I": 3, "M": 8, "O": 6, "P": 6, "R": 6, "S": 6, "W": 8, "X": 6, "Y": 6, "i": 3, "j": 4, "l": 3, "r": 5, "v": 6, "w": 8, "x": 6, "y": 6,
        "&": 8, "-": 5, "/": 6, ":": 4, "“": 7, "”": 7, "…": 8,
    ]
    /// Measured from a Mac OS 9 screen.
    private static let geneva10: [Character: Int] = [
        "A": 6, "B": 7, "C": 6, "I": 4, "M": 9, "P": 7, "R": 7, "W": 10, "a": 5, "d": 5, "e": 5, "g": 5, "i": 4, "l": 4, "o": 5, "r": 6, "x": 6, "z": 5, "®": 10,
    ]

    /// Nil when the font lacks a character, such as an emoji.
    private static func layout(_ string: String, _ font: NSFont) -> (glyphs: [CGGlyph], x: [Int], width: Int)? {
        let text = string.precomposedStringWithCanonicalMapping, units = Array(text.utf16)
        guard !units.isEmpty, text.count == units.count else { return nil }
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) else { return nil }
        var advances = [CGSize](repeating: .zero, count: units.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, units.count)
        let widths = original(font)?.widths ?? [:]
        var x: [Int] = [], end = 0
        for (character, advance) in zip(text, advances) {
            x.append(end)
            end += widths[character] ?? Int(advance.width.rounded())
        }
        return (glyphs, x, end)
    }

    static func width(_ string: String, _ font: NSFont) -> Int? { layout(string, font)?.width }

    static func raster(_ string: String, _ font: NSFont, slanted: Bool, greysEdges: Bool = true) -> Raster? {
        let key = "\(font.fontName)|\(font.pointSize)|\(slanted)|\(greysEdges)|\(string)" as NSString
        if let box = cache.object(forKey: key) { return box.raster }
        let made = make(string, font, slanted: slanted, greysEdges: greysEdges)
        cache.setObject(Box(made), forKey: key)
        return made
    }

    private static func make(_ string: String, _ font: NSFont, slanted: Bool, greysEdges: Bool) -> Raster? {
        guard let (glyphs, x, width) = layout(string, font), width < 4000 else { return nil }
        let margin = 8, up = Int(ceil(font.ascender)) + 2, down = Int(ceil(-font.descender)) + 2
        let w = width + 2 * margin, h = up + down, ascent = Int(original(font)?.ascent ?? ceil(font.ascender))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { memory -> Bool in
            guard let c = CGContext(data: memory.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: nil,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)) else { return false }
            c.setShouldAntialias(greysEdges && font.pointSize >= 12)
            c.setShouldSmoothFonts(false)
            c.setShouldSubpixelPositionFonts(false)
            let positions = x.map { CGPoint(x: margin + $0, y: down) }
            CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, c)
            return true
        }
        guard drawn else { return nil }
        if let original = original(font) {
            for (character, start) in zip(string.precomposedStringWithCanonicalMapping, x) {
                for (points, level) in [(original.removed, UInt8(0)), (original.added, 255)] {
                    for p in points[character] ?? [] { pixels[(up + p.y) * w + margin + start + p.x] = level }
                }
            }
        }
        var groups: [Int: [CGRect]] = [:]
        for y in 0..<h {
            // Leans one point for every two rows, as QuickDraw did.
            let lean = slanted ? Int(floor(Double(up - 1 - y) / 2)) : 0
            var column = 0
            while column < w {
                let level = (Int(pixels[y * w + column]) + 8) / 17, start = column
                repeat { column += 1 } while column < w && (Int(pixels[y * w + column]) + 8) / 17 == level
                if level > 0 { groups[level, default: []].append(CGRect(x: start - margin + lean, y: y - up + ascent, width: column - start, height: 1)) }
            }
        }
        return Raster(width: width, runs: groups.map { (CGFloat($0.key) / 15, $0.value) })
    }

    /// Shortens the middle until the text fits.
    static func shortened(_ string: String, _ font: NSFont, to limit: Int) -> String {
        guard let full = width(string, font), full > limit else { return string }
        let characters = Array(string)
        var low = 0, high = characters.count - 1
        func cut(_ keep: Int) -> String { String(characters.prefix((keep + 1) / 2)) + "…" + String(characters.suffix(keep / 2)) }
        while low < high {
            let middle = (low + high + 1) / 2
            if width(cut(middle), font) ?? .max <= limit { low = middle } else { high = middle - 1 }
        }
        return cut(low)
    }
}
