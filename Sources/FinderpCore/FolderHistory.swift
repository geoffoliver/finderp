import Foundation

/// The folders one window has shown, for Back and Forward.
public struct FolderHistory: Sendable {
    /// Oldest first.
    public private(set) var places: [URL]
    private var index = 0

    public init(_ folder: URL) { places = [folder] }

    public var current: URL { places[index] }
    public var back: URL? { index > 0 ? places[index - 1] : nil }
    public var forward: URL? { index + 1 < places.count ? places[index + 1] : nil }

    public mutating func visit(_ folder: URL) {
        guard Self.path(folder) != Self.path(current) else { return }
        places.removeSubrange((index + 1)...)
        places.append(folder)
        index += 1
    }

    public mutating func goBack() { if back != nil { index -= 1 } }
    public mutating func goForward() { if forward != nil { index += 1 } }

    /// Follows a folder, and those inside it, to a new place. With none, forgets
    /// them, except for the one being shown.
    public mutating func relocate(_ old: URL, to new: URL?) {
        let from = Self.path(old)
        var kept: [URL] = [], now = 0
        for (i, place) in places.enumerated() {
            let path = Self.path(place)
            var moved: URL? = place
            if path == from || path.hasPrefix(from + "/") {
                moved = new.map { URL(fileURLWithPath: Self.path($0) + path.dropFirst(from.count), isDirectory: true) } ?? (i == index ? place : nil)
            }
            // A step to the same folder would seem to do nothing.
            if let moved, kept.last.map(Self.path) != Self.path(moved) { kept.append(moved) }
            if i == index { now = kept.count - 1 }
        }
        places = kept
        index = now
    }

    private static func path(_ folder: URL) -> String { folder.standardizedFileURL.path }
}
