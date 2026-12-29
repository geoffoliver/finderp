import AppKit
import FinderpSkin

extension Notification.Name {
    static let skinAppearanceDidChange = Notification.Name("FinderpSkinAppearanceDidChange")
}

/// The current skin and its fonts. Posts a notification when either changes.
@MainActor
final class SkinAppearance {
    static let shared = SkinAppearance(defaults: .standard)

    let skin: any Skin = PlatinumSkin()
    private let defaults: UserDefaults
    private var resolved: [FontRole: ResolvedFont] = [:]
    private var observers: [any NSObjectProtocol] = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        // Picks up fonts installed or removed while running.
        let names = [NSFont.fontSetChangedNotification, Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String)]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            }
        }
    }

    func font(_ role: FontRole) -> ResolvedFont {
        if let font = resolved[role] { return font }
        let font = FontResolver.installed.resolve(role, choice: choice(for: role), defaults: skin.defaultFonts)
        resolved[role] = font
        return font
    }

    /// Nil means the skin's own default.
    func choice(for role: FontRole) -> FontChoice? {
        defaults.data(forKey: key(role)).flatMap { try? JSONDecoder().decode(FontChoice.self, from: $0) }
    }

    func setChoice(_ choice: FontChoice?, for role: FontRole) {
        defaults.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: key(role))
        changed()
    }

    private func key(_ role: FontRole) -> String { "font.\(skin.id).\(role.rawValue)" }

    private func changed() {
        resolved = [:]
        NotificationCenter.default.post(name: .skinAppearanceDidChange, object: self)
    }
}
