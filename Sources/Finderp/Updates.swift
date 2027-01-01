import Foundation
import Sparkle

/// Updates from the web page's downloads, through Sparkle.
@MainActor
struct Updates {
    var isAutomatic: () -> Bool
    var setAutomatic: (Bool) -> Void
    var check: () -> Void

    /// Nil in copies people build themselves, which an update would replace.
    /// release.sh gives downloads the address and key.
    static func system() -> Updates? {
        guard isPossible(Bundle.main.infoDictionary ?? [:]) else { return nil }
        // The functions below keep it. Sparkle asks about automatic checks itself.
        let sparkle = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        return Updates(isAutomatic: { sparkle.updater.automaticallyChecksForUpdates },
                       setAutomatic: { sparkle.updater.automaticallyChecksForUpdates = $0 },
                       check: { sparkle.checkForUpdates(nil) })
    }

    static func isPossible(_ info: [String: Any]) -> Bool { info["SUFeedURL"] is String && info["SUPublicEDKey"] is String }
}
