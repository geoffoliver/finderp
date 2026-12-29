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

    func frame(active: Bool, scale: Int) -> Canvas {
        Canvas(size, scale: scale) { skin.drawFrame(CGRect(origin: .zero, size: size), active: active) }
    }

    @Test(arguments: [1, 2]) func frameHasACrispOutline(scale: Int) {
        let c = frame(active: true, scale: scale)
        for (x, y) in [(0, 0), (199, 0), (0, 119), (199, 119), (100, 0), (0, 60)] { #expect(c.rgb(x, y) == black) }
        #expect(c.rgb(1, 60) == white)
    }
    @Test(arguments: [1, 2]) func onlyActiveTitleBarsHaveRidges(scale: Int) {
        func column(_ active: Bool) -> Set<[Int]> {
            let c = frame(active: active, scale: scale)
            return Set((4..<18).map { c.rgb(60, $0) })
        }
        #expect(column(true).contains(white))
        #expect(column(true).count >= 2)
        #expect(column(false).count == 1)
    }
    @Test(arguments: [1, 2]) func everyBoxLooksDifferentAndPressedChanges(scale: Int) {
        func pixels(_ kind: TitleBarBox, _ pressed: Bool) -> Data {
            let s = CGSize(width: 13, height: 13)
            return Canvas(s, scale: scale) { skin.drawBox(kind, in: CGRect(origin: .zero, size: s), pressed: pressed) }.rep.tiffRepresentation!
        }
        #expect(Set(TitleBarBox.allCases.map { pixels($0, false) }).count == 3)
        for kind in TitleBarBox.allCases { #expect(pixels(kind, false) != pixels(kind, true)) }
    }
    @Test func scrollKnobIsOnlyDrawnWhenThereIsSomethingToScroll() {
        let track = CGRect(x: 0, y: 0, width: 16, height: 100), knob = CGRect(x: 0, y: 30, width: 16, height: 30)
        let on = Canvas(track.size, scale: 1) { skin.drawScroller(track: track, knob: knob, vertical: true) }
        let off = Canvas(track.size, scale: 1) { skin.drawScroller(track: track, knob: nil, vertical: true) }
        #expect(on.rgb(8, 36) != on.rgb(8, 10))
        #expect(off.rgb(8, 36) == off.rgb(8, 10))
    }
    /// With tightening on, macOS draws Geneva's letters on top of each other.
    @Test func longNamesAreShortenedWithoutSquashingLetters() throws {
        let font = FontResolver.installed.resolve(.views, choice: nil, defaults: skin.defaultFonts)
        for wraps in [true, false] {
            let text = SkinText.attributed("A long name", font: font, color: .black, wraps: wraps)
            let style = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            #expect(!style.allowsDefaultTighteningForTruncation)
        }
    }
    @Test func aliasBadgeSitsAtTheBottomLeft() {
        let s = CGSize(width: 32, height: 32)
        let c = Canvas(s, scale: 1) { skin.drawAliasBadge(in: CGRect(origin: .zero, size: s)) }
        #expect(c.rep.colorAt(x: 3, y: 28)!.alphaComponent == 1)
        #expect(c.rep.colorAt(x: 28, y: 3)!.alphaComponent == 0)
    }
    @Test func folderIconIsVisibleAndCentred() {
        let c = Canvas(CGSize(width: 32, height: 32), scale: 1) { skin.drawFolderIcon(in: CGRect(x: 0, y: 0, width: 32, height: 32)) }
        #expect(c.rep.colorAt(x: 16, y: 18)!.alphaComponent == 1)
        #expect(c.rep.colorAt(x: 0, y: 0)!.alphaComponent == 0)
    }
}
