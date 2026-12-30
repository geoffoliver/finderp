import AppKit
import FinderpCore

/// The Mac's own label names and colours, as chosen in Apple's Finder.
@MainActor
enum Labels {
    /// In the order Finder lists them.
    static let order = [6, 7, 5, 2, 4, 3, 1]
    private static let names = NSWorkspace.shared.fileLabels
    private static let colors = NSWorkspace.shared.fileLabelColors

    static func tag(_ color: Int) -> FileTag? { names.indices.contains(color) && color > 0 ? FileTag(name: names[color], color: color) : nil }
    static func color(_ number: Int) -> NSColor? { colors.indices.contains(number) && number > 0 ? colors[number] : nil }

    /// `target` is nil for the menu bar, where the front window answers.
    static func menu(target: FolderWindowController?) -> NSMenu {
        let menu = NSMenu(title: "Label")
        for number in [0] + order {
            guard number == 0 || tag(number) != nil else { continue }
            let item = NSMenuItem(title: tag(number)?.name ?? "None", action: #selector(FolderWindowController.setLabel(_:)), keyEquivalent: "")
            item.tag = number
            item.target = target
            if let color = color(number) { item.image = dot(color) }
            menu.addItem(item)
        }
        return menu
    }

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: CGSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}
