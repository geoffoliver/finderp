import AppKit
import Testing
@testable import Finderp
@testable import FinderpSkin

/// Uses invented pictures: a red square with a faint blue shadow to its right.
@MainActor @Suite final class IconPicturesTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FinderpTests-\(UUID().uuidString)")
    let skin = PlatinumSkin()

    init() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("platinum"), withIntermediateDirectories: true)
        let c = IconPictures.canvas(256)
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 128, height: 256))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.3))
        c.fill(CGRect(x: 128, y: 0, width: 128, height: 256))
        let image = try #require(c.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        for name in ["folder", "trash-full"] { try data.write(to: folder.appendingPathComponent("platinum/\(name).png")) }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Colours as seen on a screen with twice the pixels, from the top left.
    func seen(_ image: NSImage, _ size: Int) throws -> (Int, Int) -> [Int] {
        let c = IconPictures.canvas(size * 2)
        c.translateBy(x: 0, y: CGFloat(size * 2))
        c.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        image.drawIcon(in: CGRect(x: 0, y: 0, width: size, height: size), selected: false)
        NSGraphicsContext.restoreGraphicsState()
        let rep = NSBitmapImageRep(cgImage: try #require(c.makeImage()))
        return { x, y in var p = [0, 0, 0, 0]; rep.getPixel(&p, atX: x, y: y); return p }
    }
    func drawn(_ kind: IconStore.Kind, _ size: Int, _ skin: any Skin) throws -> (Int, Int) -> [Int] {
        try seen(IconStore(pictures: IconPictures(folder: folder)).drawn(kind, size: CGFloat(size), skin: skin), size)
    }

    @Test(arguments: [16, 32, 64, 128]) func picturesReplaceDrawingsAtEverySize(size: Int) throws {
        for kind in [IconStore.Kind.folder, .trash(isFull: true)] {
            let at = try drawn(kind, size, skin)
            #expect(at(size / 2, size) == [255, 0, 0, 255])
            #expect((60...95).contains(at(size * 3 / 2, size)[3]))
        }
    }

    @Test func iconsWithoutPicturesAreDrawn() throws {
        func same(_ kind: IconStore.Kind, _ skin: any Skin) throws -> Bool {
            let a = try drawn(kind, 32, skin), b = try seen(IconStore(pictures: IconPictures(folder: nil)).drawn(kind, size: 32, skin: skin), 32)
            return (0..<64).allSatisfy { y in (0..<64).allSatisfy { a($0, y) == b($0, y) } }
        }
        #expect(try same(.disk, skin) && same(.computer, skin) && same(.trash(isFull: false), skin))
        #expect(try same(.folder, SystemSevenSkin()) && same(.openFolder, SystemSevenSkin()))
        #expect(try !same(.folder, skin))
    }

    @Test func openFoldersAreDotsWithoutTheShadow() throws {
        let at = try drawn(.openFolder, 32, skin)
        let colours = Set((8..<24).flatMap { y in (8..<24).map { at($0, y) } })
        #expect(colours == [[0, 0, 0, 255], [204, 204, 255, 255]])
        #expect(at(48, 32)[3] == 0)
    }

    @Test func aliasesHaveTheArrowOverThePicture() throws {
        let at = try drawn(.folderAlias, 32, skin)
        #expect(at(10, 54) == [0, 0, 0, 255] && at(10, 20) == [255, 0, 0, 255])
    }
}
