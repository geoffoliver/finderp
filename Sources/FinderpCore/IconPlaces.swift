import CoreGraphics

public enum IconArrangement: String, Codable, Sendable, CaseIterable {
    /// In rows, in the folder's order.
    case sorted
    /// Where they are put, one to a space in the grid.
    case grid
    /// Wherever they are put.
    case free
}

/// Where the icons in one folder have been put.
///
/// Places are measured in spaces of the grid, not points, so they still make
/// sense when the size of the icons changes.
public struct IconPlaces: Sendable, Equatable {
    public var arrangement: IconArrangement
    public private(set) var places: [String: CGPoint]

    public init(arrangement: IconArrangement = .sorted, places: [String: CGPoint] = [:]) {
        self.arrangement = arrangement
        self.places = places
    }

    private struct Space: Hashable {
        var x: Int, y: Int
        var point: CGPoint { CGPoint(x: x, y: y) }
    }

    /// Gives a place to each icon that has none, and returns them all in order.
    public mutating func settle(_ names: [String], columns: Int) -> [CGPoint] {
        if arrangement == .grid { cleanUp(names) }
        var taken = Set<Space>(), next = 0
        for name in names { if let place = places[name] { taken.formUnion(Self.touched(by: place)) } }
        for name in names where places[name] == nil {
            while taken.contains(Space(x: next % columns, y: next / columns)) { next += 1 }
            places[name] = CGPoint(x: next % columns, y: next / columns)
            next += 1
        }
        return names.map { places[$0] ?? .zero }
    }

    /// Moves each icon to the nearest space that is free, starting at the top.
    public mutating func cleanUp(_ names: [String]) {
        let placed = names.compactMap { name in places[name].map { (name: name, place: $0) } }
        // Icons already in a space of their own keep it.
        let order = placed.enumerated().sorted { a, b in
            let p = a.element.place, q = b.element.place
            let isExact = (p == Self.nearest(p).point, q == Self.nearest(q).point)
            if isExact.0 != isExact.1 { return isExact.0 }
            return (p.y, p.x, Double(a.offset)) < (q.y, q.x, Double(b.offset))
        }
        var search = Search()
        for (_, icon) in order { places[icon.name] = search.take(near: icon.place).point }
    }

    /// Puts icons in rows, in the order given.
    public mutating func arrange(_ names: [String], columns: Int) {
        for (i, name) in names.enumerated() { places[name] = CGPoint(x: i % columns, y: i / columns) }
    }

    /// Moves icons together, as far as the top and left edges allow.
    public mutating func move(_ moving: [String], by distance: CGVector, among names: [String]) {
        let old = moving.compactMap { name in places[name].map { (name: name, place: $0) } }
        guard let left = old.map(\.place.x).min(), let top = old.map(\.place.y).min() else { return }
        let dx = max(distance.dx, -left), dy = max(distance.dy, -top)
        var search = Search(taken: spaces(of: names, except: Set(moving)))
        for (name, place) in old {
            let new = CGPoint(x: place.x + dx, y: place.y + dy)
            places[name] = arrangement == .grid ? search.take(near: new).point : new
        }
    }

    /// Puts new icons at a point, or beside it if there are several.
    public mutating func put(_ new: [String], at point: CGPoint, among names: [String]) {
        let point = CGPoint(x: max(0, point.x), y: max(0, point.y))
        var search = Search(taken: spaces(of: names, except: Set(new)))
        for (i, name) in new.enumerated() {
            if i == 0, arrangement != .grid {
                places[name] = point
                search.taken.formUnion(Self.touched(by: point))
            } else { places[name] = search.take(near: point).point }
        }
    }

    /// Gives a renamed item its old place. Call `forget` once the old name is out of sight.
    public mutating func rename(_ old: String, to new: String) { if let place = places[old] { places[new] = place } }
    public mutating func forget(_ name: String) { places[name] = nil }

    private func spaces(of names: [String], except left: Set<String>) -> Set<Space> {
        names.reduce(into: []) { if !left.contains($1), let place = places[$1] { $0.formUnion(Self.touched(by: place)) } }
    }

    /// Saved places could hold anything, and huge numbers cannot become an Int.
    private static func whole(_ value: CGFloat) -> Int { value.isFinite ? Int(max(0, min(100_000, value))) : 0 }
    private static func nearest(_ place: CGPoint) -> Space { Space(x: whole(place.x.rounded()), y: whole(place.y.rounded())) }
    private static func touched(by place: CGPoint) -> [Space] {
        let x = Set([whole(place.x.rounded(.down)), whole(place.x.rounded(.up))]), y = Set([whole(place.y.rounded(.down)), whole(place.y.rounded(.up))])
        return x.flatMap { x in y.map { Space(x: x, y: $0) } }
    }

    /// Finds free spaces, going outwards in squares.
    private struct Search {
        var taken: Set<Space> = []
        /// How far out everything around a space is known to be taken.
        private var full: [Space: Int] = [:]

        init(taken: Set<Space> = []) { self.taken = taken }

        mutating func take(near place: CGPoint) -> Space {
            let middle = IconPlaces.nearest(place)
            var reach = full[middle] ?? 0
            while true {
                let free = ring(middle, reach).filter { !taken.contains($0) }
                func distance(_ s: Space) -> CGFloat { hypot(CGFloat(s.x) - place.x, CGFloat(s.y) - place.y) }
                if let best = free.min(by: { (distance($0), $0.y, $0.x) < (distance($1), $1.y, $1.x) }) {
                    full[middle] = reach
                    taken.insert(best)
                    return best
                }
                reach += 1
            }
        }

        private func ring(_ middle: Space, _ reach: Int) -> [Space] {
            if reach == 0 { return [middle] }
            var spaces: [Space] = []
            for i in -reach...reach {
                spaces += [Space(x: middle.x + i, y: middle.y - reach), Space(x: middle.x + i, y: middle.y + reach)]
                if abs(i) < reach { spaces += [Space(x: middle.x - reach, y: middle.y + i), Space(x: middle.x + reach, y: middle.y + i)] }
            }
            return spaces.filter { $0.x >= 0 && $0.y >= 0 }
        }
    }
}
