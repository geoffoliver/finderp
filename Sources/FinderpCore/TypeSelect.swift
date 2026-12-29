import Foundation

/// Finds the item whose name matches what is being typed.
public struct TypeSelect: Sendable {
    private var typed = ""
    private var lastTime: TimeInterval = -.infinity
    private let pause: TimeInterval = 1

    public init() {}

    /// `names` can be in any order. With no exact match, picks the name that
    /// would come next alphabetically, or the last one.
    public mutating func type(_ text: String, at time: TimeInterval, names: [String]) -> Int? {
        if time - lastTime > pause { typed = "" }
        lastTime = time
        typed += text
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let order = names.indices.sorted { names[$0].localizedStandardCompare(names[$1]) == .orderedAscending }
        return order.first { names[$0].range(of: typed, options: options.union(.anchored)) != nil }
            ?? order.first { names[$0].compare(typed, options: options, locale: .current) == .orderedDescending }
            ?? order.last
    }
}
