import Foundation

/// Names for new items, and checks on names people type.
public enum FileNames {
    public enum Style: Sendable { case plain, copy, alias }

    static let longest = 255

    /// Names to try in turn until one is free. It never runs out.
    static func candidates(_ style: Style, for name: String, isFolder: Bool) -> some Sequence<String> {
        var (base, suffix) = style == .copy && !isFolder ? split(name) : (name, "")
        var first = 1
        switch style {
        case .plain: break
        case .alias: suffix = " alias"
        case .copy:
            // A copy of "a copy 2" is "a copy 3".
            if let match = base.wholeMatch(of: /(.+) copy(?: (\d+))?/), let number = match.2 == nil ? 1 : Int(match.2!), number < .max / 2 {
                base = String(match.1)
                first = number + 1
            }
        }
        let word = style == .copy ? " copy" : ""
        return (first...).lazy.map { [base, suffix] number in
            let tail = style == .alias ? suffix + (number == 1 ? "" : " \(number)") : word + (number == 1 ? "" : " \(number)") + suffix
            var start = base
            while start.utf8.count + tail.utf8.count > longest, !start.isEmpty { start.removeLast() }
            return start + tail
        }
    }

    /// Splits off an extension, with its dot.
    private static func split(_ name: String) -> (String, String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ending = name[dot...]
        return ending.count > 1 && !ending.contains(" ") ? (String(name[..<dot]), String(ending)) : (name, "")
    }

    /// The name to store on disk for one typed by a person, who sees ":" as "/".
    public static func stored(_ typed: String, replacing old: String) throws -> String {
        func bad(_ reason: String) -> FileOperationError { .badName(reason) }
        if typed.isEmpty { throw bad("A name can’t be empty.") }
        if typed.contains(":") { throw bad("A name can’t contain a colon (:).") }
        if typed.contains("\0") { throw bad("That name can’t be used.") }
        if typed == "." || typed == ".." { throw bad("That name can’t be used.") }
        if typed.hasPrefix("."), !old.hasPrefix(".") { throw bad("A name that starts with a dot would hide the item.") }
        if typed.utf8.count > longest { throw bad("That name is too long.") }
        return typed.replacingOccurrences(of: "/", with: ":")
    }
}
