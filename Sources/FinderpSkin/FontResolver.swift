import AppKit

public enum FontRole: String, CaseIterable, Sendable {
    /// Title bars and buttons.
    case system
    /// Icon names and lists.
    case views
}

public struct FontChoice: Codable, Hashable, Sendable {
    public var family: String
    public var size: Double
    public var smooth: Bool

    public init(family: String, size: Double, smooth: Bool = true) {
        self.family = family
        self.size = size
        self.smooth = smooth
    }
}

public struct SkinFonts: Sendable {
    public var system: FontChoice
    public var views: FontChoice
    /// Whether text that is not smooth still has grey edges from size 12 up.
    public var greysEdges: Bool

    public init(system: FontChoice, views: FontChoice, greysEdges: Bool = true) {
        self.system = system
        self.views = views
        self.greysEdges = greysEdges
    }

    public subscript(role: FontRole) -> FontChoice { role == .system ? system : views }
}

public struct ResolvedFont {
    public let font: NSFont
    /// The family in use, or nil for the macOS system font.
    public let family: String?
    public let requested: String
    public let smooth: Bool
    var greysEdges = true
    public var isFallback: Bool { family != requested }
}

/// Finds an installed font for each role. A missing font is never an error.
@MainActor
public struct FontResolver {
    public typealias Lookup = (_ family: String, _ size: CGFloat) -> NSFont?
    private let lookup: Lookup

    public init(lookup: @escaping Lookup) { self.lookup = lookup }

    public static let installed = FontResolver { family, size in
        // Checking the family first stops macOS substituting another font.
        guard NSFontManager.shared.availableFontFamilies.contains(family) else { return nil }
        // Two fonts are called Chicago. This one has the original letters and widths.
        if family == "Chicago", let original = NSFont(name: "ChicagoBold", size: size) { return original }
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
            ?? NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: family]), size: size)
    }

    public func resolve(_ role: FontRole, choice: FontChoice?, defaults: SkinFonts) -> ResolvedFont {
        let wanted = choice ?? defaults[role]
        let size = CGFloat(min(72, max(6, wanted.size)))
        let families = [wanted.family, defaults[role].family, role == .system ? "Chicago" : "Geneva"]
        for family in families {
            if let font = lookup(family, size) {
                return ResolvedFont(font: font, family: family, requested: wanted.family, smooth: wanted.smooth, greysEdges: defaults.greysEdges)
            }
        }
        return ResolvedFont(font: .systemFont(ofSize: size), family: nil, requested: wanted.family, smooth: wanted.smooth, greysEdges: defaults.greysEdges)
    }
}
