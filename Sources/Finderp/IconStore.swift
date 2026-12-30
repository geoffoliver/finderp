import AppKit
import FinderpCore
import FinderpSkin
import UniformTypeIdentifiers

/// Supplies icons without making the main thread wait for a disk.
@MainActor
final class IconStore {
    static let shared = IconStore()

    private struct Loaded: @unchecked Sendable { let image: NSImage }

    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [String: [(NSImage) -> Void]] = [:]
    private var folderIcons: [String: NSImage] = [:]
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "finderp.icons"
        q.maxConcurrentOperationCount = 8
        q.qualityOfService = .userInitiated
        return q
    }()

    private init() { cache.countLimit = 4000 }

    /// Returns something to show now. If a better icon has to be read from
    /// disk, `later` is called with it.
    /// `size` is how large it will be drawn, which matters for dotted icons.
    func icon(for item: FileItem, size: CGFloat, skin: any Skin, later: @escaping (NSImage) -> Void) -> NSImage {
        if item.kind == .folder, item.isVolume { return diskIcon(skin) }
        if item.kind == .folder { return OpenFolders.shared.contains(item.url) ? openFolderIcon(skin, size: size) : folderIcon(skin) }
        let key = "\(item.isAlias ? skin.id : "")|\(item.url.path)|\(item.modified?.timeIntervalSinceReferenceDate ?? 0)"
        if let image = cache.object(forKey: key as NSString) { return image }
        if waiting[key] != nil {
            waiting[key]?.append(later)
        } else {
            waiting[key] = [later]
            let path = item.url.path, url = item.url, isAlias = item.isAlias
            let aliasIcon = Loaded(image: folderIcon(skin, alias: true))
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

    /// The small icon for a title bar or path menu.
    func titleIcon(for folder: URL, skin: any Skin, isTrash: Bool = false) -> NSImage {
        let isComputer = FolderPath.isComputer(folder), isDisk = FolderPath.isDisk(folder)
        return NSImage(size: CGSize(width: 16, height: 16), flipped: true) { rect in
            MainActor.assumeIsolated { isTrash ? skin.drawTrashIcon(in: rect) : isComputer ? skin.drawComputerIcon(in: rect) : isDisk ? skin.drawDiskIcon(in: rect) : skin.drawFolderIcon(in: rect) }
            return true
        }
    }

    private func diskIcon(_ skin: any Skin) -> NSImage {
        let key = skin.id + "|disk"
        if let image = folderIcons[key] { return image }
        let image = NSImage(size: CGSize(width: 32, height: 32), flipped: true) { rect in
            MainActor.assumeIsolated { skin.drawDiskIcon(in: rect) }
            return true
        }
        folderIcons[key] = image
        return image
    }

    private func openFolderIcon(_ skin: any Skin, size: CGFloat) -> NSImage {
        let key = "\(skin.id)|open|\(size)"
        if let image = folderIcons[key] { return image }
        let image = NSImage(size: CGSize(width: size, height: size), flipped: true) { rect in
            MainActor.assumeIsolated { skin.drawOpenFolderIcon(in: rect) }
            return true
        }
        folderIcons[key] = image
        return image
    }

    private func folderIcon(_ skin: any Skin, alias: Bool = false) -> NSImage {
        let key = skin.id + (alias ? "|alias" : "")
        if let image = folderIcons[key] { return image }
        let image = NSImage(size: CGSize(width: 32, height: 32), flipped: true) { rect in
            MainActor.assumeIsolated {
                skin.drawFolderIcon(in: rect)
                if alias { skin.drawAliasBadge(in: rect) }
            }
            return true
        }
        folderIcons[key] = image
        return image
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
