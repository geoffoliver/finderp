import Foundation

/// One of the Mac's own tags. `color` is macOS's number for it: 0 for none,
/// then gray, green, purple, blue, yellow, red and orange.
public struct FileTag: Sendable, Hashable {
    public let name: String
    public let color: Int
    public init(name: String, color: Int) {
        self.name = name
        self.color = color
    }
}

/// Reads and writes tags where macOS keeps them. Its own call for this takes
/// the colours from custom tags, and follows links to their originals.
enum TagStore {
    static let tagsName = "com.apple.metadata:_kMDItemUserTags"
    static let infoName = "com.apple.FinderInfo"
    /// The byte and bits that hold the older single label, which some apps still read.
    private static let labelByte = 9, labelBits: UInt8 = 0x0E, infoSize = 32

    struct State: Sendable, Equatable {
        var tags: [FileTag]
        /// The colour an item shows. As in Finder, the last one added.
        var color: Int { tags.last { $0.color != 0 }?.color ?? 0 }
    }

    static func read(_ url: URL) throws -> State {
        if let data = try attribute(tagsName, url),
           let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String], !list.isEmpty {
            return State(tags: list.map(tag))
        }
        // Labelled before tags existed, or by an old app.
        let color = label(in: try attribute(infoName, url))
        return State(tags: color == 0 ? [] : [FileTag(name: standardNames[color], color: color)])
    }

    static func write(_ state: State, to url: URL) throws {
        let old = try attribute(tagsName, url)
        let new = state.tags.isEmpty ? nil : try PropertyListSerialization.data(
            fromPropertyList: state.tags.map { "\($0.name)\n\($0.color)" }, format: .binary, options: 0)
        try set(tagsName, new, url)
        do { try setLabel(state.color, url) } catch {
            try? set(tagsName, old, url)
            throw error
        }
    }

    /// macOS's own names, used only for labels that have no name stored.
    private static let standardNames = ["", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]

    private static func tag(_ stored: String) -> FileTag {
        let parts = stored.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let color = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return FileTag(name: String(parts.first ?? ""), color: (0...7).contains(color) ? color : 0)
    }

    private static func label(in info: Data?) -> Int {
        guard let info, info.count == infoSize else { return 0 }
        return Int((info[info.startIndex + labelByte] & labelBits) >> 1)
    }

    private static func setLabel(_ color: Int, _ url: URL) throws {
        let old = try attribute(infoName, url)
        guard label(in: old) != color, try !FileTree.info(url).isLink else { return }
        var bytes = [UInt8](old ?? Data())
        if bytes.count != infoSize { bytes = [UInt8](repeating: 0, count: infoSize) }
        bytes[labelByte] = bytes[labelByte] & ~labelBits | UInt8(color) << 1
        try set(infoName, bytes.allSatisfy { $0 == 0 } ? nil : Data(bytes), url)
    }

    // MARK: Extended attributes

    /// Nil if there is none, or the disk cannot have any.
    private static func attribute(_ name: String, _ url: URL) throws -> Data? {
        for _ in 0..<5 {
            let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
            if size > 0 {
                var data = Data(count: size)
                let got = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
                if got >= 0 { return data.prefix(got) }
            } else if size == 0 { return Data() }
            switch errno {
            // It grew between the two calls.
            case ERANGE: continue
            // Links cannot have some attributes, which gives EPERM.
            case ENOATTR, ENOTSUP, EPERM: return nil
            default: throw SystemError(code: errno)
            }
        }
        throw SystemError(code: ERANGE)
    }

    private static func set(_ name: String, _ data: Data?, _ url: URL) throws {
        if let data {
            let status = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
            guard status == 0 else { throw SystemError(code: errno) }
        } else if removexattr(url.path, name, XATTR_NOFOLLOW) != 0, errno != ENOATTR { throw SystemError(code: errno) }
    }
}

extension stat {
    var isLink: Bool { st_mode & S_IFMT == S_IFLNK }
}
