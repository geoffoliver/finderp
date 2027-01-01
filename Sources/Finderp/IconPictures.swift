import AppKit
import FinderpSkin

/// Icons from picture files, one large PNG each, such as `platinum/folder.png`.
/// The skin draws any that have none.
@MainActor
final class IconPictures {
    /// Where build-app.sh puts them.
    static let builtIn = IconPictures(folder: Bundle.main.resourceURL?.appendingPathComponent("Icons"))

    private let folder: URL?
    private var originals: [String: CGImage?] = [:]

    init(folder: URL?) { self.folder = folder }

    func image(_ name: String, size: CGFloat, skin: any Skin) -> NSImage? {
        guard let original = original(name, skin) else { return nil }
        let image = NSImage(size: CGSize(width: size, height: size))
        // For ordinary screens, and those with twice the pixels.
        for scale in [1, 2] {
            let rep = NSBitmapImageRep(cgImage: Self.scaled(original, to: Int(size) * scale))
            rep.size = image.size
            image.addRepresentation(rep)
        }
        return image
    }

    /// The solid parts of a picture, which leaves out its shadow, in points from the top left.
    func outline(_ name: String, size: CGFloat, skin: any Skin) -> ((Int, Int) -> Bool)? {
        guard let original = original(name, skin) else { return nil }
        let size = Int(size), canvas = Self.canvas(size)
        canvas.draw(Self.scaled(original, to: size), in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let solid = (0..<size * size).map { data[$0 * 4 + 3] > 140 }
        return { x, y in (0..<size).contains(x) && (0..<size).contains(y) && solid[y * size + x] }
    }

    private func original(_ name: String, _ skin: any Skin) -> CGImage? {
        let path = "\(skin.id)/\(name).png"
        if let known = originals[path] { return known }
        let image = (folder?.appendingPathComponent(path)).flatMap { try? Data(contentsOf: $0) }.flatMap(NSBitmapImageRep.init(data:))?.cgImage
        originals[path] = .some(image)
        return image
    }

    /// Halved step by step, so that no detail is skipped.
    private static func scaled(_ image: CGImage, to pixels: Int) -> CGImage {
        var image = image
        while image.width >= pixels * 4 { image = resized(image, to: image.width / 2) }
        return resized(image, to: pixels)
    }

    private static func resized(_ image: CGImage, to pixels: Int) -> CGImage {
        let canvas = canvas(pixels)
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return canvas.makeImage() ?? image
    }

    static func canvas(_ pixels: Int) -> CGContext {
        let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.interpolationQuality = .high
        return canvas
    }
}
