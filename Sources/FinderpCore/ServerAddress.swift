import Foundation

/// A server's address, as typed by a person.
public struct ServerAddress: Sendable, Equatable {
    public enum Problem: LocalizedError, Sendable, Equatable {
        case empty, notAnAddress, unknownScheme(String), slashInPassword

        public var errorDescription: String? {
            switch self {
            case .empty: "Type the address of a server."
            case .notAnAddress: "That is not a server’s address. One looks like “smb://server/share”."
            case .unknownScheme(let scheme): "Finderp can’t connect to “\(scheme)” addresses."
            case .slashInPassword: "An address can’t have a password with “/” in it. Leave the password out, and macOS will ask for it."
            }
        }
    }

    /// For connecting. This has the password, if one was typed.
    public let url: URL
    /// For showing and remembering. This never has a password.
    public let text: String
    /// The server's name, for messages.
    public let name: String

    private static let schemes: Set<String> = ["smb", "cifs", "afp", "nfs", "ftp", "http", "https"]

    /// Without a scheme, the address is for SMB. Windows' own form, "\\server\share", works too.
    public init(typed: String) throws(Problem) {
        var typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { throw .empty }
        if typed.hasPrefix("\\\\") { typed = typed.replacingOccurrences(of: "\\", with: "/") }
        if typed.hasPrefix("//") { typed.removeFirst(2) }
        var scheme = "smb", rest = Substring(typed)
        if let mark = typed.range(of: "://") {
            scheme = typed[..<mark.lowerBound].lowercased()
            rest = typed[mark.upperBound...]
        }
        guard Self.schemes.contains(scheme) else { throw .unknownScheme(scheme) }
        // These would end the address early, but shares and passwords can have them.
        let escaped = rest.replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "?", with: "%3F")
        guard var parts = URLComponents(string: "\(scheme)://\(escaped)"), let url = parts.url, let host = parts.host, !host.isEmpty else {
            throw Self.hasSlashInPassword(rest) ? .slashInPassword : .notAnAddress
        }
        // What follows ":" was taken for a port, so part of a password would be shown and kept.
        if parts.user == nil, parts.port != nil, parts.path.contains("@") { throw .slashInPassword }
        parts.password = nil
        guard let text = parts.string else { throw .notAnAddress }
        self.url = url
        self.text = text
        name = host.range(of: "._smb._tcp.").map { String(host[..<$0.lowerBound]) } ?? host
    }

    private static func hasSlashInPassword(_ rest: Substring) -> Bool {
        guard let slash = rest.firstIndex(of: "/") else { return false }
        return rest[..<slash].contains(":") && rest[slash...].contains("@")
    }
}
