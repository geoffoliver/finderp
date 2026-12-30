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

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// The folder that new windows open to.
    var newWindowFolder: URL {
        get { defaults.string(forKey: "newWindowFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? .homeDirectory }
        set { set(newValue.path, "newWindowFolder") }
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
    /// Columns in list views, besides the name.
    var columns: Set<SortKey> {
        get { defaults.stringArray(forKey: "columns").map { Set($0.compactMap(SortKey.init)) } ?? [.modified, .size, .kind] }
        set { set(newValue.map(\.rawValue).sorted(), "columns") }
    }

    private func set(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .preferencesDidChange, object: self)
    }
}
