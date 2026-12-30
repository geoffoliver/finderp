import Foundation

public enum SortKey: String, Codable, Sendable, CaseIterable {
    case name, size, kind, modified, created

    public var title: String {
        switch self {
        case .name: "Name"
        case .size: "Size"
        case .kind: "Kind"
        case .modified: "Date Modified"
        case .created: "Date Created"
        }
    }
}

public struct FolderSort: Codable, Sendable, Hashable {
    public var key: SortKey
    public var ascending: Bool

    public init(key: SortKey = .name, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }

    public func sorted(_ items: [FileItem]) -> [FileItem] {
        items.sorted { a, b in
            var order: ComparisonResult = switch key {
            case .name: a.name.localizedStandardCompare(b.name)
            case .size: compare(a.sizeToShow ?? -1, b.sizeToShow ?? -1)
            case .kind: a.kindDescription.localizedStandardCompare(b.kindDescription)
            case .modified: compare(a.modified ?? .distantPast, b.modified ?? .distantPast)
            case .created: compare(a.created ?? .distantPast, b.created ?? .distantPast)
            }
            if !ascending { order = order.reversed }
            // Ties always read A to Z, whichever way the column is sorted.
            if order == .orderedSame { order = a.name.localizedStandardCompare(b.name) }
            if order == .orderedSame { order = compare(a.url.path, b.url.path) }
            return order == .orderedAscending
        }
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }
}

private extension ComparisonResult {
    var reversed: ComparisonResult {
        switch self {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }
}
