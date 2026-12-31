import Foundation

/// Part of a name to look for. Each word must be somewhere in the name.
/// Capitals and accents make no difference.
public struct NameQuery: Sendable, Equatable {
    let words: [String]

    /// Nil if nothing was typed.
    public init?(_ typed: String) {
        // macOS stores a slash in a name as a colon.
        words = typed.replacingOccurrences(of: "/", with: ":").split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty { return nil }
    }

    /// `name` is as it is on disk.
    func matches(_ name: String) -> Bool {
        words.allSatisfy { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// The same question for Spotlight.
    var spotlight: String {
        words.map { word in
            let safe = word.reduce(into: "") { text, character in
                if #"\"*"#.contains(character) { text.append("\\") }
                text.append(character)
            }
            return "kMDItemFSName == \"*\(safe)*\"cd"
        }.joined(separator: " && ")
    }
}
