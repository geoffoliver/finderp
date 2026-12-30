import AppKit
import FinderpCore

/// What the folder window needs from an icon view or a list view.
@MainActor
protocol FolderContent: NSViewController {
    var selectedURLs: Set<URL> { get set }
    var focusView: NSView { get }
    /// The size that would show everything, including scroll bars.
    var idealSize: CGSize { get }
    var onOpen: (([FileItem]) -> Void)? { get set }
    var onSelectionChange: (() -> Void)? { get set }
    /// The menu for a right click, on the selected items or on empty space.
    var contextMenu: ((_ onItems: Bool) -> NSMenu)? { get set }
    var renamer: Renamer { get }
    /// Edits an item's name in place. `typed` is an earlier attempt to carry on from.
    func beginRenaming(_ url: URL, typed: String?)
    func scrollToSelection()
    /// Decides about drags over this view.
    var drop: DropHandler? { get set }
    /// The folder a drag is over, if it is one of the items here.
    var dropTarget: URL? { get set }
    /// Called with items dragged to the Trash in the Dock, which leaves the moving to us.
    var onTrash: (([URL]) -> Void)? { get set }
    func dragBegan(_ urls: [URL])
    func dragEnded(_ operation: NSDragOperation)
    /// Where an item's icon is on screen, or nil if it cannot be seen.
    func iconFrame(for url: URL) -> CGRect?
    func show(_ tree: FolderTree)
    func appearanceChanged()
    /// Redraws folder icons after a window opens or closes.
    func openFoldersChanged()
}

extension NSDragOperation {
    /// What another app may do with items dragged from here.
    static let offered: NSDragOperation = [.copy, .move, .generic, .link, .delete]
}

extension NSDraggingItem {
    /// Drags a picture of one part of a cell, starting from where it is.
    @MainActor func show(_ cell: NSView, only part: CGRect?, in view: NSView) {
        guard let part, !part.isEmpty, let picture = cell.bitmapImageRepForCachingDisplay(in: part) else { return }
        guard let context = NSGraphicsContext(bitmapImageRep: picture)?.cgContext else { return }
        // AppKit has already hidden the icons being dragged, so `cacheDisplay`
        // would leave them out. This draws the right way up.
        context.translateBy(x: -part.minX, y: part.maxY)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        cell.draw(part)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: part.size)
        image.addRepresentation(picture)
        setDraggingFrame(view.convert(part, from: cell), contents: image)
    }
}

extension NSResponder {
    /// Does what the Rename command does, wherever the window implements it.
    func renameByKey() { _ = nextResponder?.tryToPerform(#selector(FolderWindowController.renameSelection(_:)), with: nil) }
}

extension NSResponder {
    /// The same for Quick Look.
    func quickLookByKey() { _ = nextResponder?.tryToPerform(#selector(FolderWindowController.quickLook(_:)), with: nil) }
}

extension NSEvent {
    /// Whether a press that ended with `up` moved too far to be a click.
    func becameDrag(endingWith up: NSEvent?) -> Bool {
        guard let up, up.type == .leftMouseUp, up.windowNumber == windowNumber else { return false }
        return hypot(up.locationInWindow.x - locationInWindow.x, up.locationInWindow.y - locationInWindow.y) > 4
    }

    /// One click with no modifier keys.
    var isPlainClick: Bool { clickCount == 1 && modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty }

    /// The space bar, on its own.
    var isPlainSpace: Bool { characters == " " && modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty }

    /// Return or Enter, on its own.
    var isPlainReturn: Bool {
        (specialKey == .carriageReturn || specialKey == .enter) && modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    }
}

extension NSView {
    /// Converts to screen coordinates, or nil if scrolled or hidden out of sight.
    func onScreen(_ rect: CGRect) -> CGRect? {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor, visibleRect.intersects(rect) else { return nil }
        return window.convertToScreen(convert(rect, to: nil))
    }
}
