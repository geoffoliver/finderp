import Foundation

/// One thing to do to files. `FileOperationQueue` carries it out.
public enum FileOperation: Sendable, Equatable {
    case copy([URL], into: URL)
    case move([URL], into: URL)
    case duplicate([URL])
    /// Makes an alias beside each item.
    case makeAlias([URL])
    /// The name as typed, where "/" is allowed.
    case rename(URL, to: String)
    case newFolder(in: URL)
    case trash([URL])
    /// Cannot be undone. Ask first.
    case deletePermanently([URL])
    case label([URL], LabelChange)
    case undo(UndoRecord)
}

public enum LabelChange: Sendable, Equatable {
    case add(FileTag)
    case remove(name: String)
    /// Takes away every tag that has a colour.
    case clear

    func applied(to tags: [FileTag]) -> [FileTag] {
        switch self {
        case .add(let tag): tags.contains { $0.name == tag.name } ? tags : tags + [tag]
        case .remove(let name): tags.filter { $0.name != name }
        case .clear: tags.filter { $0.color == 0 }
        }
    }
}

/// How to reverse an operation. Reversing gives another record, for Redo.
public struct UndoRecord: Sendable, Equatable {
    public enum Action: Sendable { case copy, move, duplicate, makeAlias, rename, newFolder, trash, label }
    enum Step: Sendable, Equatable {
        case move(from: URL, to: URL)
        /// Moves something the operation made to the Trash.
        case remove(URL)
        case restore(fromTrash: URL, to: URL)
        case tag(URL, TagStore.State)
    }

    /// What was first done, for "Undo Move" and "Redo Move".
    public let action: Action
    /// In the order they were recorded. Reverse them from the end.
    let steps: [Step]

    public struct Relocation: Sendable, Equatable {
        public let old: URL
        /// Nil if the item is now in the Trash.
        public let new: URL?
    }

    /// Whether undoing takes something back out of the Trash.
    public var needsTrash: Bool { steps.contains { if case .restore = $0 { true } else { false } } }

    /// Items that are no longer where they were.
    public var relocations: [Relocation] {
        steps.compactMap { step in
            switch step {
            case .move(let now, let before): Relocation(old: before, new: now)
            case .restore(_, let before): Relocation(old: before, new: nil)
            case .remove, .tag: nil
            }
        }
    }

    /// Paths of the folders whose contents changed, apart from the Trash.
    public var folders: Set<String> {
        Set(steps.flatMap { step in
            switch step {
            case .move(let now, let before): [now, before]
            case .restore(_, let url), .remove(let url), .tag(let url, _): [url]
            }
        }.map { $0.deletingLastPathComponent().standardizedFileURL.path })
    }
}

public struct FileOperationResult: Sendable, Equatable {
    public struct Failure: Sendable, Equatable {
        public let url: URL
        public let error: FileOperationError
    }

    /// Where new, moved and renamed items are now.
    public var created: [URL] = []
    public var skipped: [URL] = []
    public var failures: [Failure] = []
    /// Left alone because their disk has no Trash.
    public var withoutTrash: [URL] = []
    /// Gone for good.
    public var deleted: [URL] = []
    public var wasCancelled = false
    /// Covers what was done, even if some of it failed.
    public var undo: UndoRecord?

    public init() {}

    /// Items that are no longer where they were.
    public var relocations: [UndoRecord.Relocation] {
        (undo?.relocations ?? []) + deleted.map { UndoRecord.Relocation(old: $0, new: nil) }
    }

    /// Paths of folders worth reading again. A failure can mean a window was
    /// out of date, so those count too.
    public var foldersToRead: Set<String> {
        (undo?.folders ?? []).union((deleted + failures.map(\.url)).map { $0.deletingLastPathComponent().standardizedFileURL.path })
    }
}

/// `completedBytes` covers only what has to be copied.
public struct FileOperationProgress: Sendable, Equatable {
    public var completedBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var completedItems = 0
    public var totalItems = 0
    /// The selected item being worked on.
    public var itemName = ""
}

/// Something already has the name an item needs.
public struct FileConflict: Sendable, Equatable {
    public let source: URL
    public let existing: URL
    /// If false, replacing deletes the existing item for good.
    public let hasTrash: Bool
}

public enum ConflictChoice: Sendable { case keepBoth, replace, skip, stop }

public struct ConflictAnswer: Sendable {
    public let choice: ConflictChoice
    public let forAll: Bool
    public init(_ choice: ConflictChoice, forAll: Bool = false) {
        self.choice = choice
        self.forAll = forAll
    }
}

public enum FileOperationError: LocalizedError, Sendable, Equatable {
    case missing(name: String)
    case notAFolder(name: String)
    case nameTaken(name: String)
    case badName(String)
    case insideItself(name: String)
    case containsOriginal(name: String)
    case isDisk(name: String)
    case containsDisk(name: String)
    case locked(name: String)
    case notPermitted(name: String)
    case diskFull(name: String)
    case changed(name: String)
    case originalNotRemoved(name: String)
    case notPutBack(name: String, path: String)
    /// The server it is on, or was going to, went away.
    case disconnected(name: String)
    case other(name: String, reason: String)

    public var errorDescription: String? {
        func shown(_ name: String) -> String { "“\(name.replacingOccurrences(of: ":", with: "/"))”" }
        return switch self {
        case .missing(let name): "\(shown(name)) can’t be found. It may have been moved or deleted."
        case .notAFolder(let name): "\(shown(name)) is not a folder."
        case .nameTaken(let name): "There is already an item named \(shown(name)) here."
        case .badName(let reason): reason
        case .insideItself(let name): "The folder \(shown(name)) can’t be put inside itself."
        case .containsOriginal(let name): "\(shown(name)) can’t replace the folder it is in."
        case .isDisk(let name): "\(shown(name)) is a disk, so it can’t be moved, renamed or deleted here."
        case .containsDisk(let name): "\(shown(name)) has a disk inside it. Eject the disk first."
        case .locked(let name): "\(shown(name)) is locked."
        case .notPermitted(let name): "You don’t have permission to use \(shown(name)), or to change the folder it is in or going to."
        case .diskFull(let name): "There isn’t enough room for \(shown(name))."
        case .changed(let name): "\(shown(name)) changed while it was being moved, so it was left where it was."
        case .originalNotRemoved(let name): "\(shown(name)) was copied, but the original could not be fully removed."
        case .notPutBack(let name, let path): "\(shown(name)) could not be put back. It is now at \(path)."
        case .disconnected(let name): "\(shown(name)) was not finished, because the connection to the server or disk was lost."
        case .other(let name, let reason): "\(shown(name)): \(reason)"
        }
    }
}
