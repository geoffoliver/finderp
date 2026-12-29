import Foundation

extension Notification.Name {
    static let openFoldersDidChange = Notification.Name("FinderpOpenFoldersDidChange")
}

/// Which folders are open in a window. Their icons are dotted everywhere else.
@MainActor
final class OpenFolders {
    static let shared = OpenFolders()
    private var paths = NSCountedSet()

    func contains(_ folder: URL) -> Bool { paths.contains(folder.standardizedFileURL.path) }
    func add(_ folder: URL) {
        paths.add(folder.standardizedFileURL.path)
        NotificationCenter.default.post(name: .openFoldersDidChange, object: self)
    }
    func remove(_ folder: URL) {
        paths.remove(folder.standardizedFileURL.path)
        NotificationCenter.default.post(name: .openFoldersDidChange, object: self)
    }
}
