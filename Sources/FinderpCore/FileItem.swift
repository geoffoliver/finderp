import Foundation

public enum ItemKind: String, Sendable, Hashable, Codable {
    case folder, package, application, document
}

/// One entry in a folder, as it was when the folder was read.
public struct FileItem: Sendable, Hashable, Identifiable {
    public let url: URL
    /// The name to show, which may omit a hidden extension.
    public let name: String
    public let kind: ItemKind
    public let kindDescription: String
    public let size: Int64?
    public let created: Date?
    public let modified: Date?
    public let isAlias: Bool
    public let isHidden: Bool
    /// True for a disk or share that appears here as a folder.
    public let isVolume: Bool
    /// True for a share on a server, as far as the system's list of disks says.
    public let isServer: Bool
    public let tags: [String]
    /// macOS's number for the label colour to show, or 0 for none.
    public let labelColor: Int
    /// How much a disk can hold. How much is free is slow to find out, so it is
    /// asked separately.
    public let capacity: Int64?
    /// How much a folder or package holds, if that has been worked out.
    public internal(set) var folderSize: Int64?

    public var id: URL { url }
    public var isPackage: Bool { kind == .package || kind == .application }
    /// The name with its extension, even if macOS hides that. Folders have none.
    public var fullName: String {
        let ending = "." + url.pathExtension
        return kind == .folder || ending == "." || name.lowercased().hasSuffix(ending.lowercased()) ? name : name + ending
    }
    public var isEjectable: Bool { isVolume && url.standardizedFileURL.path != "/" }
    /// A file's size, what a folder holds if known, or how much a disk can hold.
    public var sizeToShow: Int64? { size ?? folderSize ?? capacity }
    /// Whether it takes adding up to know how much this holds.
    var needsMeasuring: Bool { size == nil && kind != .document && !isAlias && !isVolume }

    public init(
        url: URL, name: String, kind: ItemKind, kindDescription: String, size: Int64? = nil,
        created: Date? = nil, modified: Date? = nil, isAlias: Bool = false, isHidden: Bool = false,
        isVolume: Bool = false, tags: [String] = [], labelColor: Int = 0, capacity: Int64? = nil, isServer: Bool = false
    ) {
        self.url = url
        self.name = name
        self.kind = kind
        self.kindDescription = kindDescription
        self.size = size
        self.created = created
        self.modified = modified
        self.isAlias = isAlias
        self.isHidden = isHidden
        self.isVolume = isVolume
        self.tags = tags
        self.labelColor = labelColor
        self.capacity = capacity
        self.isServer = isServer
    }

    static let resourceKeys: [URLResourceKey] = [
        .localizedNameKey, .isDirectoryKey, .isPackageKey, .isApplicationKey, .localizedTypeDescriptionKey,
        .fileSizeKey, .creationDateKey, .contentModificationDateKey, .isAliasFileKey, .isHiddenKey, .isVolumeKey, .tagNamesKey,
    ]

    /// Reads an item's details from disk. Aliases are described, not followed.
    public init(url: URL) throws {
        let v = try url.resourceValues(forKeys: Set(Self.resourceKeys))
        let isDirectory = v.isDirectory ?? false
        let kind: ItemKind =
            if v.isApplication == true { .application }
            else if isDirectory, v.isPackage == true { .package }
            else if isDirectory { .folder }
            else { .document }
        // Most items have no tags, so only those that do are looked at closely.
        // For a link, macOS gives the tags of its original instead.
        let mayHaveTags = v.tagNames?.isEmpty == false || v.isAliasFile == true
        let state = mayHaveTags ? try? TagStore.read(url) : nil
        self.init(
            url: url, name: v.localizedName ?? url.lastPathComponent, kind: kind,
            kindDescription: v.localizedTypeDescription ?? "Document",
            size: isDirectory ? nil : v.fileSize.map(Int64.init),
            created: v.creationDate, modified: v.contentModificationDate,
            isAlias: v.isAliasFile ?? false, isHidden: v.isHidden ?? false, isVolume: v.isVolume ?? false, tags: state?.tags.map(\.name) ?? [],
            labelColor: state?.color ?? 0, 
            capacity: v.isVolume == true ? (try? url.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity).map(Int64.init) : nil)
    }
}
