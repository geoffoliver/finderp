import AppKit
import FinderpCore
import FinderpSkin
import UniformTypeIdentifiers

/// Supplies icons without making the main thread wait for a disk.
@MainActor
final class IconStore {
    static let shared = IconStore()

    /// Icons that come from the skin.
    enum Kind: Hashable { case folder, openFolder, folderAlias, disk, server, computer, trash(isFull: Bool) }

    private struct Loaded: @unchecked Sendable { let image: NSImage }

    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [String: [(NSImage) -> Void]] = [:]
    private struct Drawing: Hashable { let kind: Kind, size: CGFloat, skin: String }
    private var drawings: [Drawing: NSImage] = [:]
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "finderp.icons"
        q.maxConcurrentOperationCount = 8
        q.qualityOfService = .userInitiated
        return q
    }()

    /// Changing these forgets the icons made from the old ones.
    var pictures: IconPictures {
        didSet {
            drawings = [:]
            cache.removeAllObjects()
        }
    }

    init(pictures: IconPictures = .builtIn) {
        self.pictures = pictures
        cache.countLimit = 4000
    }

    /// Returns something to show now. If a better icon has to be read from
    /// disk, `later` is called with it.
    /// `size` is how large it will be drawn, as the skin's icons differ by size.
    func icon(for item: FileItem, size: CGFloat, skin: any Skin, later: @escaping (NSImage) -> Void) -> NSImage {
        if item.kind == .folder {
            return drawn(item.isServer ? .server : item.isVolume ? .disk : OpenFolders.shared.contains(item.url) ? .openFolder : .folder, size: size, skin: skin)
        }
        let key = "\(item.isAlias ? "\(skin.id) \(size)" : "")|\(item.url.path)|\(item.modified?.timeIntervalSinceReferenceDate ?? 0)"
        if let image = cache.object(forKey: key as NSString) { return image }
        if waiting[key] != nil {
            waiting[key]?.append(later)
        } else {
            waiting[key] = [later]
            let path = item.url.path, url = item.url, isAlias = item.isAlias
            let aliasIcon = Loaded(image: drawn(.folderAlias, size: size, skin: skin))
            queue.addOperation {
                let loaded = isAlias && ItemOpener.leadsToFolder(url) ? aliasIcon : Loaded(image: NSWorkspace.shared.icon(forFile: path))
                Task { @MainActor in self.finish(key, loaded.image) }
            }
        }
        let type = item.isPackage ? UTType.application : UTType(filenameExtension: item.url.pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    private func finish(_ key: String, _ image: NSImage) {
        cache.setObject(image, forKey: key as NSString)
        waiting.removeValue(forKey: key)?.forEach { $0(image) }
    }

    /// An icon from the skin, made for the size it is seen at.
    func drawn(_ kind: Kind, size: CGFloat, skin: any Skin) -> NSImage {
        let key = Drawing(kind: kind, size: size, skin: skin.id)
        if let image = drawings[key] { return image }
        let image = picture(kind, size: size, skin: skin) ?? NSImage(size: CGSize(width: size, height: size), flipped: true) { rect in
            MainActor.assumeIsolated {
                switch kind {
                case .folder: skin.drawFolderIcon(in: rect)
                case .openFolder: skin.drawOpenFolderIcon(in: rect)
                case .folderAlias:
                    skin.drawFolderIcon(in: rect)
                    skin.drawAliasBadge(in: rect)
                case .disk: skin.drawDiskIcon(in: rect)
                case .server: skin.drawServerIcon(in: rect)
                case .computer: skin.drawComputerIcon(in: rect)
                case .trash(let isFull): skin.drawTrashIcon(in: rect, isFull: isFull)
                }
            }
            return true
        }
        drawings[key] = image
        return image
    }

    /// The same icon made from a picture file, if there is one.
    private func picture(_ kind: Kind, size: CGFloat, skin: any Skin) -> NSImage? {
        func drawing(_ draw: @escaping @MainActor (CGRect) -> Void) -> NSImage {
            NSImage(size: CGSize(width: size, height: size), flipped: true) { rect in
                MainActor.assumeIsolated { draw(rect) }
                return true
            }
        }
        switch kind {
        case .folder: return pictures.image("folder", size: size, skin: skin)
        case .openFolder:
            guard let inside = pictures.outline("folder", size: size, skin: skin) else { return nil }
            return drawing { skin.drawDots(in: $0, inside: inside) }
        case .folderAlias:
            guard let folder = pictures.image("folder", size: size, skin: skin) else { return nil }
            return drawing {
                folder.draw(in: $0, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                skin.drawAliasBadge(in: $0)
            }
        case .disk: return pictures.image("disk", size: size, skin: skin)
        case .server: return pictures.image("server", size: size, skin: skin)
        case .computer: return pictures.image("computer", size: size, skin: skin)
        case .trash(let isFull): return pictures.image(isFull ? "trash-full" : "trash-empty", size: size, skin: skin)
        }
    }
}

extension NSImage {
    /// Draws the right way up in a flipped view. Selected icons are darkened,
    /// those of hidden items are paler, and `tint` is a label's colour.
    func drawIcon(in rect: CGRect, selected: Bool, dimmed: Bool = false, tint: NSColor? = nil) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if dimmed { context.setAlpha(0.5) }
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        if let tint {
            // White becomes the colour and black stays black, as in Mac OS 9.
            // Most of the icon's own colour goes first, or blue folders would
            // turn a yellow label green.
            context.saveGState()
            context.setBlendMode(.saturation)
            context.setFillColor(gray: 0.5, alpha: 0.85)
            context.fill(rect)
            context.setBlendMode(.multiply)
            context.setFillColor(tint.cgColor)
            context.fill(rect)
            context.restoreGState()
            draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        if selected {
            NSColor(deviceWhite: 0, alpha: 0.5).setFill()
            rect.fill(using: .sourceAtop)
        }
        context.endTransparencyLayer()
    }
}
