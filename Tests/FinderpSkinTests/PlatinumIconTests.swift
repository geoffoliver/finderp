import AppKit
import Testing
@testable import FinderpSkin

@MainActor @Suite struct PlatinumIconTests {
    func draw(_ icon: PlatinumIcon, _ size: Int, scale: Int = 1) -> Canvas {
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        return Canvas(r.size, scale: scale) { icon.draw(in: r) }
    }
    func pixel(_ c: Canvas, _ x: Int, _ y: Int) -> [Int] {
        var p = [Int](repeating: 0, count: 4)
        c.rep.getPixel(&p, atX: x, y: y)
        return p
    }
    /// How many blocks of two by two pixels are not one colour.
    func mixedBlocks(_ c: Canvas) -> Int {
        var count = 0
        for y in stride(from: 0, to: c.rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: c.rep.pixelsWide, by: 2) {
                let first = pixel(c, x, y)
                if [(1, 0), (0, 1), (1, 1)].contains(where: { pixel(c, x + $0.0, y + $0.1) != first }) { count += 1 }
            }
        }
        return count
    }

    @Test(arguments: PlatinumIcon.allCases, [16, 32]) func smallIconsAreSharpOnRetinaScreens(icon: PlatinumIcon, size: Int) {
        #expect(mixedBlocks(draw(icon, size, scale: 2)) == 0)
    }
    @Test(arguments: PlatinumIcon.allCases, [64, 128]) func largeIconsAreNotEnlargedPixels(icon: PlatinumIcon, size: Int) {
        #expect(mixedBlocks(draw(icon, size)) > size)
    }
    @Test(arguments: PlatinumIcon.allCases.filter { $0 != .disk }, [16, 32, 64, 128]) func iconsFillTheirHeightAndLeaveACornerClear(icon: PlatinumIcon, size: Int) {
        let c = draw(icon, size), part = size / 16
        func hasInk(_ rows: Range<Int>) -> Bool { rows.contains { y in (0..<size).contains { pixel(c, $0, y)[3] > 200 } } }
        #expect(hasInk(0..<2 * part) && hasInk(size - part..<size))
        #expect(pixel(c, size - 1, 0)[3] == 0)
        #expect(pixel(c, size * 3 / 8, size / 4)[3] == 255)
    }
    @Test(arguments: [16, 32, 64, 128]) func aFullTrashLooksDifferent(size: Int) {
        let empty = draw(.trash, size), full = draw(.fullTrash, size)
        let changed = (0..<size * size).count { pixel(empty, $0 % size, $0 / size) != pixel(full, $0 % size, $0 / size) }
        #expect(changed > size * size / 10)
    }
    /// Opening a folder must not seem to move it.
    @Test(arguments: [16, 32]) func theFolderFitsItsDottedOutline(size: Int) {
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        let folder = draw(.folder, size), open = Canvas(r.size, scale: 1) { PlatinumSkin().drawOpenFolderIcon(in: r) }
        for y in 0..<size {
            for x in 0..<size where pixel(folder, x, y)[3] == 255 { #expect(pixel(open, x, y)[3] == 255, "\(x), \(y)") }
        }
    }
    /// A drive is low and wide, so it sits on the ground with space above.
    @Test(arguments: [16, 32, 64, 128]) func aDiskSitsAtTheBottom(size: Int) {
        let c = draw(.disk, size)
        func ink(_ rows: Range<Int>) -> Int { rows.reduce(0) { n, y in n + (0..<size).count { pixel(c, $0, y)[3] > 100 } } }
        #expect(ink(0..<size * 13 / 32) == 0)
        #expect(ink(size - size / 16..<size) > 0)
        #expect(ink(size * 11 / 16..<size * 7 / 8) > size * size * 3 / 16 * 8 / 10)
    }
    @Test(arguments: [PlatinumIcon.disk, .server], [16, 32, 64, 128]) func aDrivesLampIsGreenAboveRed(icon: PlatinumIcon, size: Int) {
        let c = draw(icon, size), all = (0..<size).flatMap { y in (0..<size).map { ($0, y) } }
        let green = all.filter { let p = pixel(c, $0.0, $0.1); return p[1] > 150 && p[0] < 60 && p[2] < 60 }
        let red = all.filter { let p = pixel(c, $0.0, $0.1); return p[0] > 150 && p[1] < 60 && p[2] < 60 }
        #expect(!green.isEmpty && !red.isEmpty)
        #expect((green.map(\.1).max() ?? size) < (red.map(\.1).min() ?? 0))
    }
    @Test(arguments: [PlatinumIcon.trash, .fullTrash], [16, 32, 64, 128]) func theTrashHasASolidShadow(icon: PlatinumIcon, size: Int) {
        let p = pixel(draw(icon, size), size * (icon == .trash ? 24 : 28) / 32, size * 25 / 32)
        #expect(p[3] == 255 && p[0] < 60, "\(p)")
    }
}
