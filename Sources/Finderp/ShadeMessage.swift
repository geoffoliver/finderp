import AppKit

/// Tells Xounds that a window collapsed or expanded, so it can play its sounds.
/// Accessibility has no word for this, and Xounds would hear only a resize. So
/// this speaks as WindowShade Redux does, by the same developer. The message is
/// not documented; see docs/sounds.md.
enum ShadeMessage: String {
    /// Keeps Xounds from playing a resize sound as well.
    case willChange = "com.totallynotmalicious.WindowShadeRedux.window-state-will-change"
    case changed = "com.totallynotmalicious.WindowShadeRedux.window-state-changed"

    /// Set by the app as it starts. Tests leave it out, as it would play sounds.
    @MainActor static var send: ((ShadeMessage, [String: Any]) -> Void)?

    static func post(_ message: ShadeMessage, _ contents: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(.init(message.rawValue), object: nil, userInfo: contents, deliverImmediately: true)
    }

    static func contents(window: Int, shaded: Bool) -> [String: Any] {
        ["WindowID": window, "ProcessID": Int(ProcessInfo.processInfo.processIdentifier),
         "OldState": shaded ? 0 : 1, "NewState": shaded ? 1 : 0,
         "WasInDock": false, "IsInDock": false, "SoundIsDue": true, "SoundWasPlayed": false]
    }
}
