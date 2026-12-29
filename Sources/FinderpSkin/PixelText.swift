import AppKit
import CoreText

/// Text made of whole points, like the bitmap fonts of Mac OS 9. The outline
/// fonts give nearly the same letter shapes when drawn small without smoothing.
/// As in Mac OS 9, sizes from 12 up get grey edges.
@MainActor
enum PixelText {
    struct Raster {
        let width: Int
        /// Rectangles measured from the top left, grouped by how solid they are.
        let runs: [(alpha: CGFloat, rects: [CGRect])]
    }

    private final class Box { let raster: Raster?; init(_ r: Raster?) { raster = r } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 3000; return c }()

    /// Letter widths of the original Geneva 10, where they differ from the
    /// outline font's rounded widths. Measured from a Mac OS 9 screen.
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
        let measured = font.familyName == "Geneva" && font.pointSize == 10
        var x: [Int] = [], end = 0
        for (character, advance) in zip(text, advances) {
            x.append(end)
            end += (measured ? geneva10[character] : nil) ?? Int(advance.width.rounded())
        }
        return (glyphs, x, end)
    }

    static func width(_ string: String, _ font: NSFont) -> Int? { layout(string, font)?.width }

    static func raster(_ string: String, _ font: NSFont, slanted: Bool) -> Raster? {
        let key = "\(font.fontName)|\(font.pointSize)|\(slanted)|\(string)" as NSString
        if let box = cache.object(forKey: key) { return box.raster }
        let made = make(string, font, slanted: slanted)
        cache.setObject(Box(made), forKey: key)
        return made
    }

    private static func make(_ string: String, _ font: NSFont, slanted: Bool) -> Raster? {
        guard let (glyphs, x, width) = layout(string, font), width < 4000 else { return nil }
        let margin = 8, up = Int(ceil(font.ascender)) + 2, down = Int(ceil(-font.descender)) + 2
        let w = width + 2 * margin, h = up + down
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { memory -> Bool in
            guard let c = CGContext(data: memory.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: nil,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)) else { return false }
            c.setShouldAntialias(font.pointSize >= 12)
            c.setShouldSmoothFonts(false)
            c.setShouldSubpixelPositionFonts(false)
            let positions = x.map { CGPoint(x: margin + $0, y: down) }
            CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, c)
            return true
        }
        guard drawn else { return nil }
        var groups: [Int: [CGRect]] = [:]
        for y in 0..<h {
            // Leans one point for every two rows, as QuickDraw did.
            let lean = slanted ? Int(floor(Double(up - 1 - y) / 2)) : 0
            var column = 0
            while column < w {
                let level = (Int(pixels[y * w + column]) + 8) / 17, start = column
                repeat { column += 1 } while column < w && (Int(pixels[y * w + column]) + 8) / 17 == level
                if level > 0 { groups[level, default: []].append(CGRect(x: start - margin + lean, y: y - 2, width: column - start, height: 1)) }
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
