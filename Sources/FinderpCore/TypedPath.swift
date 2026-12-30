import Foundation

/// Finds what a path typed by a person leads to.
public enum TypedPath {
    public enum Target: Sendable, Equatable {
        case folder(URL)
        /// Anything else, to be shown in the folder it is in.
        case item(URL)
    }

    public enum Problem: LocalizedError, Sendable, Equatable {
        case empty, nothingThere(String), notPermitted(String)

        public var errorDescription: String? {
            switch self {
            case .empty: "Type the path of a folder."
            case .nothingThere(let path): "There is nothing at “\(path)”."
            case .notPermitted(let path): "You don’t have permission to look at “\(path)”."
            }
        }
    }

    private static let queue = DispatchQueue(label: "finderp.typed-path", qos: .userInitiated, attributes: .concurrent)

    /// A path that does not start with "/" or "~" is looked for in `base`.
    /// This may wait for a server, but never on the caller's thread.
    public static func resolve(_ typed: String, from base: URL) async throws -> Target {
        try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result { try target(typed, from: base) }) }
        }
    }

    private static func target(_ typed: String, from base: URL) throws -> Target {
        let path = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty { throw Problem.empty }
        let full = (path as NSString).expandingTildeInPath
        let url = (full.hasPrefix("/") ? URL(fileURLWithPath: full) : base.appendingPathComponent(full)).standardizedFileURL
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw [EACCES, EPERM].contains(errno) ? Problem.notPermitted(path) : Problem.nothingThere(path)
        }
        if case .folder(let folder) = try? ItemOpener.target(for: url) { return .folder(folder) }
        return .item(url)
    }
}
