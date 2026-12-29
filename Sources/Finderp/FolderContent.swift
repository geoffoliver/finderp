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
    func show(_ items: [FileItem])
    func appearanceChanged()
}
