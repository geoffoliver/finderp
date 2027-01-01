import AppKit
import FinderpCore

extension Notification.Name {
    static let preferencesDidChange = Notification.Name("FinderpPreferencesDidChange")
}

/// Choices that apply to every window. Fonts belong to the skin instead.
@MainActor
final class Preferences {
    enum GridSpacing: String { case tight, wide }

    static let shared = Preferences(defaults: .standard)
    static let optionalColumns: [SortKey] = [.modified, .created, .size, .kind]
    /// What the menus offer to sort by, whichever columns are showing.
    static let sortKeys: [SortKey] = [.name] + optionalColumns

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// The folder that new windows open to.
    var newWindowFolder: URL {
        get { defaults.string(forKey: "newWindowFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? .homeDirectory }
        set { set(newValue.path, "newWindowFolder") }
    }
    /// Whether a folder opens in the window it was opened from.
    var reusesWindow: Bool {
        get { defaults.bool(forKey: "reusesWindow") }
        set { set(newValue, "reusesWindow") }
    }
    var gridSpacing: GridSpacing {
        get { defaults.string(forKey: "gridSpacing").flatMap(GridSpacing.init) ?? .wide }
        set { set(newValue.rawValue, "gridSpacing") }
    }
    var usesRelativeDates: Bool {
        get { defaults.object(forKey: "usesRelativeDates") as? Bool ?? true }
        set { set(newValue, "usesRelativeDates") }
    }
    var showsHiddenFiles: Bool {
        get { defaults.bool(forKey: "showsHiddenFiles") }
        set { set(newValue, "showsHiddenFiles") }
    }
    /// Shows every file's extension, including those macOS hides.
    var showsExtensions: Bool {
        get { defaults.bool(forKey: "showsExtensions") }
        set { set(newValue, "showsExtensions") }
    }
    func name(of item: FileItem) -> String { showsExtensions ? item.fullName : item.name }
    /// Whether double-clicking a title bar collapses the window.
    var collapsesOnDoubleClick: Bool {
        get { defaults.object(forKey: "collapsesOnDoubleClick") as? Bool ?? true }
        set { set(newValue, "collapsesOnDoubleClick") }
    }
    /// In icon views, in points. Multiples of 32 keep the skin's icons crisp.
    static let iconSizes: [(name: String, size: CGFloat)] = [("Standard", 32), ("Large", 64), ("Extra Large", 128)]
    var iconSize: CGFloat {
        get {
            let saved = defaults.double(forKey: "iconSize")
            return Self.iconSizes.contains { $0.size == saved } ? saved : 32
        }
        set { set(Double(newValue), "iconSize") }
    }
    /// Whether folders open when a drag is held over them.
    var springsFolders: Bool {
        get { defaults.object(forKey: "springsFolders") as? Bool ?? true }
        set { set(newValue, "springsFolders") }
    }
    /// In seconds.
    var springDelay: Double {
        get { defaults.object(forKey: "springDelay") as? Double ?? 0.7 }
        set { set(newValue, "springDelay") }
    }
    /// Whether lists work out how much each folder holds.
    var calculatesFolderSizes: Bool {
        get { defaults.bool(forKey: "calculatesFolderSizes") }
        set { set(newValue, "calculatesFolderSizes") }
    }
    /// Columns in list views, besides the name.
    var columns: Set<SortKey> {
        get { defaults.stringArray(forKey: "columns").map { Set($0.compactMap(SortKey.init)) } ?? [.modified, .size, .kind] }
        set { set(newValue.map(\.rawValue).sorted(), "columns") }
    }
    /// Addresses, the latest first. `ServerAddress.text` leaves passwords out.
    var recentServers: [String] { defaults.stringArray(forKey: "recentServers") ?? [] }

    func rememberServer(_ address: String) { setServers([address] + recentServers.filter { $0.caseInsensitiveCompare(address) != .orderedSame }) }
    func forgetServer(_ address: String) { setServers(recentServers.filter { $0 != address }) }
    /// No window shows these all the time, so nothing is told of the change.
    private func setServers(_ servers: [String]) { defaults.set(Array(servers.prefix(10)), forKey: "recentServers") }

    /// The paths of folders with windows, for the next start, the front one last. Nothing is told of the change.
    var openFolders: [String] {
        get { defaults.stringArray(forKey: "openFolders") ?? [] }
        set { if newValue != openFolders { defaults.set(newValue, forKey: "openFolders") } }
    }

    /// Whether someone chose to go without Full Disk Access, so as not to ask at every start.
    var declinedDiskAccess: Bool {
        get { defaults.bool(forKey: "declinedDiskAccess") }
        set { defaults.set(newValue, forKey: "declinedDiskAccess") }
    }

    private func set(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .preferencesDidChange, object: self)
    }
}
