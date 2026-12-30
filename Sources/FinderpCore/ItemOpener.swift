import Foundation

public enum OpenTarget: Sendable, Equatable {
    case folder(URL)
    case launch(URL)
}

public enum OpenError: LocalizedError, Equatable {
    case originalNotFound(name: String)
    case missing(name: String)

    public var errorDescription: String? {
        switch self {
        case .originalNotFound(let name): "The original item for “\(name)” can’t be found."
        case .missing(let name): "“\(name)” can’t be found. It may have been moved or deleted."
        }
    }
}

/// Decides what opening an item means. This reads the disk and may wait for a
/// server, so call `resolve` from the main thread and never `target`.
public enum ItemOpener {
    private static let queue = DispatchQueue(label: "finderp.item-opener", qos: .userInitiated, attributes: .concurrent)

    public static func resolve(_ url: URL) async throws -> OpenTarget {
        try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result { try target(for: url) }) }
        }
    }

    /// Whether an alias ends at a folder. Never connects to a server or asks
    /// for a password, so it is safe for choosing icons. Reads the disk.
    public static func leadsToFolder(_ url: URL) -> Bool {
        if case .folder = try? target(for: url, quietly: true) { true } else { false }
    }

    /// Where an alias ends, or the item itself. Nil if nothing is there. Also
    /// never asks anything, and also reads the disk.
    public static func original(of url: URL) -> URL? {
        switch try? target(for: url, quietly: true) {
        case .folder(let found), .launch(let found): found
        case nil: nil
        }
    }

    static func target(for url: URL, quietly: Bool = false) throws -> OpenTarget {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isAliasFileKey]
        var current = url.standardizedFileURL
        // Finite, so aliases that point at each other cannot loop forever.
        for step in 0..<16 {
            // A fresh URL avoids values cached by an earlier read.
            current = URL(fileURLWithPath: current.path)
            guard let v = try? current.resourceValues(forKeys: keys) else {
                throw step == 0 ? OpenError.missing(name: url.lastPathComponent) : .originalNotFound(name: url.lastPathComponent)
            }
            if v.isAliasFile == true {
                guard let next = try? followOnce(current, quietly: quietly), next != current else {
                    throw OpenError.originalNotFound(name: url.lastPathComponent)
                }
                current = next
                continue
            }
            return v.isDirectory == true && v.isPackage != true ? .folder(current) : .launch(current)
        }
        throw OpenError.originalNotFound(name: url.lastPathComponent)
    }

    private static func followOnce(_ url: URL, quietly: Bool) throws -> URL {
        if let path = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            return URL(fileURLWithPath: path, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
        }
        return try URL(resolvingAliasFileAt: url, options: quietly ? [.withoutUI, .withoutMounting] : []).standardizedFileURL
    }
}
