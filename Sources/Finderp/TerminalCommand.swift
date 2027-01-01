import Foundation

/// The `finderp` command, which is a link to a script inside the app.
@MainActor
struct TerminalCommand {
    enum State: Equatable {
        case missing, installed
        /// A link to another copy of Finderp, which may be gone.
        case elsewhere(String)
        /// Something else has the name.
        case taken
    }

    struct Problem: LocalizedError { let errorDescription: String? }

    private static let inApp = "/Contents/Resources/bin/finderp"
    let link: URL, script: URL
    /// Runs a shell command as an administrator. Returns false if the person cancelled.
    var asAdministrator: (String) throws -> Bool = { try TerminalCommand.askForPassword($0) }

    /// /usr/local/bin is on the PATH of every Mac, but may not exist yet.
    static let system = TerminalCommand(link: URL(fileURLWithPath: "/usr/local/bin/finderp"),
                                        script: URL(fileURLWithPath: Bundle.main.bundlePath + inApp))

    var state: State {
        if let end = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) {
            if end == script.path { return .installed }
            return end.hasSuffix(".app" + Self.inApp) ? .elsewhere(end) : .taken
        }
        var info = stat()
        return lstat(link.path, &info) == 0 ? .taken : .missing
    }

    /// Does nothing if the person cancels.
    func install() throws {
        // macOS runs a download that was never moved from a place that changes each time.
        if script.path.contains("/AppTranslocation/") { throw Problem(errorDescription: "Move Finderp to the Applications folder and open it again first.") }
        guard FileManager.default.isExecutableFile(atPath: script.path) else { throw Problem(errorDescription: "This copy of Finderp does not include the command.") }
        let old: String?
        switch state {
        case .installed: return
        case .taken: throw Problem(errorDescription: "Something else is at \(link.path), and has been left alone.")
        case .missing: old = nil
        case .elsewhere(let end): old = end
        }
        let folder = link.deletingLastPathComponent().path
        if FileManager.default.isWritableFile(atPath: folder) {
            if old != nil { try FileManager.default.removeItem(at: link) }
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: script.path)
        } else {
            // Looks again, because typing a password takes a while.
            let at = Self.quoted(link.path)
            let check = old.map { "[ \"$(/usr/bin/readlink \(at))\" = \(Self.quoted($0)) ]" } ?? "[ ! -e \(at) ] && [ ! -L \(at) ]"
            guard try asAdministrator("/bin/mkdir -p \(Self.quoted(folder)) && \(check) && /bin/ln -sfn \(Self.quoted(script.path)) \(at)") else { return }
        }
        guard state == .installed else { throw Problem(errorDescription: "The link at \(link.path) could not be made.") }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private static func askForPassword(_ command: String) throws -> Bool {
        let text = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        // In this process, so that macOS names Finderp when it asks.
        NSAppleScript(source: "do shell script \"\(text)\" with prompt \"Finderp wants to add the finderp command.\" with administrator privileges")?.executeAndReturnError(&error)
        guard let error else { return true }
        if error[NSAppleScript.errorNumber] as? Int == -128 { return false }
        throw Problem(errorDescription: error[NSAppleScript.errorMessage] as? String ?? "macOS did not say why.")
    }
}
