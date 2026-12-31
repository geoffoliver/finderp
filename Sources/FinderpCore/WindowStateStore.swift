import CoreGraphics
import Foundation

public enum ViewMode: String, Codable, Sendable { case icons, smallIcons, list }

/// Identifies a folder by its volume and its path on that volume.
public struct FolderKey: Hashable, Sendable {
    public let volume: String
    public let path: String

    public init(volume: String, path: String) {
        self.volume = volume
        self.path = path
    }

    var storageKey: String { volume + "|" + path }

    /// Reads the disk. Use `resolveAsync` from the main thread.
    static func resolve(_ folder: URL) -> FolderKey? {
        guard let v = try? folder.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey, .volumeURLForRemountingKey]),
              let root = v.volume?.path
        else { return nil }
        // Servers often have no identifier. Their address is steadier than the
        // mount point, which changes when two shares have the same name. Any
        // user name or password in the address is left out.
        var address = v.volumeURLForRemounting.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        address?.user = nil
        address?.password = nil
        let path = folder.standardizedFileURL.path
        let relative = root != "/" && path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
        return FolderKey(volume: v.volumeUUIDString ?? address?.string ?? root, path: relative.isEmpty ? "/" : relative)
    }

    /// Keys for an item's old and new places. Only the new one still exists.
    static func resolve(old: URL, new: URL) -> (old: FolderKey, new: FolderKey)? {
        guard let key = resolve(new) else { return nil }
        let oldPath = old.standardizedFileURL.path, newPath = new.standardizedFileURL.path
        let disk = newPath.hasSuffix(key.path) ? String(newPath.dropLast(key.path.count)) : ""
        guard oldPath.hasPrefix(disk + "/") else { return nil }
        return (FolderKey(volume: key.volume, path: String(oldPath.dropFirst(disk.count))), key)
    }

    public static func resolveAsync(_ folder: URL) async -> FolderKey? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: resolve(folder)) }
        }
    }
}

/// A window with a tab, standing on the bottom of the screen.
public struct PopUpPlace: Codable, Sendable, Equatable {
    public var tabX: CGFloat
    /// The bottom of its screen.
    public var bottom: CGFloat
    /// The size inside its edges.
    public var content: CGSize
    public var isOpen: Bool
    /// From the window's left edge to the tab, or nil for as near as it goes.
    public var tabOffset: CGFloat?

    public init(tabX: CGFloat, bottom: CGFloat, content: CGSize, isOpen: Bool, tabOffset: CGFloat? = nil) {
        self.tabX = tabX
        self.bottom = bottom
        self.content = content
        self.isOpen = isOpen
        self.tabOffset = tabOffset
    }
}

public struct FolderViewState: Codable, Sendable, Equatable {
    /// The full frame, even while the window is shaded.
    public var frame: CGRect
    public var viewMode: ViewMode
    public var sort: FolderSort
    public var isShaded: Bool
    public var columnWidths: [String: Double]?
    /// Paths from this folder. Missing in files saved by earlier versions.
    public var expandedFolders: [String]?
    /// Nil means kept sorted.
    public var arrangement: IconArrangement?
    /// Where icons were put, by file name, in spaces of the grid. Kept while they are sorted.
    public var iconPlaces: [String: CGPoint]?
    /// Nil for an ordinary window. `frame` is then where it was as one.
    public var popUp: PopUpPlace?

    public init(frame: CGRect, viewMode: ViewMode = .icons, sort: FolderSort = FolderSort(), isShaded: Bool = false, columnWidths: [String: Double]? = nil,
                expandedFolders: [String]? = nil, arrangement: IconArrangement? = nil, iconPlaces: [String: CGPoint]? = nil, popUp: PopUpPlace? = nil) {
        self.frame = frame
        self.viewMode = viewMode
        self.sort = sort
        self.isShaded = isShaded
        self.columnWidths = columnWidths
        self.expandedFolders = expandedFolders
        self.arrangement = arrangement
        self.iconPlaces = iconPlaces
        self.popUp = popUp
    }
}

/// Remembers each folder's window in one JSON file.
public actor WindowStateStore {
    private let file: URL
    private var states: [String: FolderViewState]?
    private var pendingSave: Task<Void, Never>?

    public init(file: URL) { self.file = file }

    public static var defaultFile: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Finderp/WindowState.json")
    }

    public func state(for key: FolderKey) -> FolderViewState? {
        loaded()[key.storageKey]
    }

    public func set(_ state: FolderViewState, for key: FolderKey) {
        var all = loaded()
        guard all[key.storageKey] != state else { return }
        all[key.storageKey] = state
        changed(all)
    }

    /// Call after a folder is renamed or moved, so that it and the folders
    /// inside it keep their windows. Does nothing between disks.
    public func relocate(_ old: URL, to new: URL) async {
        let keys = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: FolderKey.resolve(old: old, new: new)) }
        }
        guard let keys else { return }
        let from = keys.old.storageKey, to = keys.new.storageKey
        var all = loaded()
        let moving = all.filter { $0.key == from || $0.key.hasPrefix(from + "/") }
        guard !moving.isEmpty else { return }
        moving.keys.forEach { all[$0] = nil }
        for (key, state) in moving { all[to + key.dropFirst(from.count)] = state }
        changed(all)
    }

    private func changed(_ all: [String: FolderViewState]) {
        states = all
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await self?.flush() }
        }
    }

    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let states else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(states).write(to: file, options: .atomic)
        } catch {
            NSLog("Finderp could not save window positions: \(error)")
        }
    }

    private func loaded() -> [String: FolderViewState] {
        if let states { return states }
        var result: [String: FolderViewState] = [:]
        if let data = try? Data(contentsOf: file) {
            do { result = try JSONDecoder().decode([String: FolderViewState].self, from: data) } catch {
                let aside = file.appendingPathExtension("damaged")
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: file, to: aside)
            }
        }
        states = result
        return result
    }
}
