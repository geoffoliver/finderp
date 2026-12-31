import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore
@testable import FinderpSkin

@MainActor @Suite struct IconStoreTests {
    let skin = PlatinumSkin()

    /// What is seen on an ordinary screen, or one with twice the pixels.
    func pixels(_ size: Int, scale: Int, _ draw: (CGRect) -> Void) throws -> [Int] {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size * scale, pixelsHigh: size * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(CGRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return (0..<rep.pixelsHigh).flatMap { y in
            (0..<rep.pixelsWide).flatMap { x in
                var p = [Int](repeating: 0, count: 4)
                rep.getPixel(&p, atX: x, y: y)
                return p
            }
        }
    }
    func item(isVolume: Bool, isServer: Bool) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/Nowhere/Thing"), name: "Thing", kind: .folder, kindDescription: "", isVolume: isVolume, isServer: isServer)
    }

    /// Small icons stay sharp and large ones detailed only if made at the size they are seen at.
    @Test(arguments: [16, 32, 64, 128], [1, 2]) func iconsAreDrawnForTheirSize(size: Int, scale: Int) throws {
        for (icon, isVolume, isServer) in [(PlatinumIcon.folder, false, false), (.disk, true, false), (.server, true, true)] {
            let image = IconStore.shared.icon(for: item(isVolume: isVolume, isServer: isServer), size: CGFloat(size), skin: skin) { _ in }
            let seen = try pixels(size, scale: scale) { image.drawIcon(in: $0, selected: false) }, wanted = try pixels(size, scale: scale) { icon.draw(in: $0) }
            let difference = zip(seen, wanted).map { abs($0 - $1) }.max() ?? 255
            #expect(difference <= 3, "\(icon) differs by \(difference)")
        }
    }
}
