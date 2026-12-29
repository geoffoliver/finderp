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
    /// Where an item's icon is on screen, or nil if it cannot be seen.
    func iconFrame(for url: URL) -> CGRect?
    func show(_ tree: FolderTree)
    func appearanceChanged()
    /// Redraws folder icons after a window opens or closes.
    func openFoldersChanged()
}

extension NSView {
    /// Converts to screen coordinates, or nil if scrolled or hidden out of sight.
    func onScreen(_ rect: CGRect) -> CGRect? {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor, visibleRect.intersects(rect) else { return nil }
        return window.convertToScreen(convert(rect, to: nil))
    }
}
