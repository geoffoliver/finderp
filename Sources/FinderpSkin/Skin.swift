import AppKit

public struct SkinMetrics: Sendable {
    public var titleBarHeight: CGFloat
    /// Thickness of the left, right and bottom window edges.
    public var border: CGFloat
    public var boxSize: CGFloat
    public var boxInset: CGFloat
    public var scrollerWidth: CGFloat
    public var infoBarHeight: CGFloat
    public var headerHeight: CGFloat
}

public struct SkinPalette: Sendable {
    public var window: NSColor
    public var content: NSColor
    public var text: NSColor
    public var inactiveText: NSColor
    /// Behind the names of selected icons.
    public var selection: NSColor
    public var selectedText: NSColor
    /// Behind selected list rows.
    public var rowSelection: NSColor
    public var rowSelectedText: NSColor
    public var line: NSColor
}

public enum TitleBarBox: CaseIterable, Sendable { case close, zoom, collapse }

/// How a kind of window looks. Drawing expects flipped views (origin top left)
/// and whole-point rectangles, which stay crisp at every display scale.
@MainActor
public protocol Skin: AnyObject {
    var id: String { get }
    var name: String { get }
    var metrics: SkinMetrics { get }
    var palette: SkinPalette { get }
    var defaultFonts: SkinFonts { get }

    func drawFrame(_ rect: CGRect, active: Bool)
    func drawTitle(_ title: String, in titleBar: CGRect, between: ClosedRange<CGFloat>, font: ResolvedFont, active: Bool)
    func drawBox(_ box: TitleBarBox, in rect: CGRect, pressed: Bool)
    func drawGrowBox(in rect: CGRect, active: Bool)
    func drawInfoBar(in rect: CGRect)
    /// `knob` is nil when everything already fits.
    func drawScroller(track: CGRect, knob: CGRect?, vertical: Bool)
    func drawScrollArrow(_ direction: ScrollArrow, in rect: CGRect, pressed: Bool, enabled: Bool)
    func drawHeaderCell(_ title: String, in rect: CGRect, sorted: Bool, ascending: Bool, font: ResolvedFont)
    func drawFolderIcon(in rect: CGRect)
    /// Drawn over an icon of the same size to mark an alias.
    func drawAliasBadge(in rect: CGRect)
}

public enum ScrollArrow: CaseIterable, Sendable { case up, down, left, right }

/// Draws text the same way everywhere, including the "Smooth text" choice.
public enum SkinText {
    @MainActor
    public static func attributed(_ string: String, font: ResolvedFont, color: NSColor, alignment: NSTextAlignment = .left,
                                  wraps: Bool = false, slanted: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingMiddle
        // Tightening draws Geneva's letters on top of each other.
        style.allowsDefaultTighteningForTruncation = false
        var attributes: [NSAttributedString.Key: Any] = [.font: font.font, .foregroundColor: color, .paragraphStyle: style]
        if slanted { attributes[.obliqueness] = 0.2 }
        return NSAttributedString(string: string, attributes: attributes)
    }

    @MainActor
    public static func lineHeight(_ font: ResolvedFont) -> CGFloat {
        ceil(font.font.ascender - font.font.descender + font.font.leading)
    }

    /// Draws one line, centred vertically.
    @MainActor
    public static func drawLine(_ text: NSAttributedString, in rect: CGRect, font: ResolvedFont) {
        let height = lineHeight(font)
        draw(text, in: CGRect(x: rect.minX, y: rect.minY + floor((rect.height - height) / 2), width: rect.width, height: height), font: font)
    }

    @MainActor
    public static func draw(_ text: NSAttributedString, in rect: CGRect, font: ResolvedFont) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.shouldAntialias = font.smooth
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        context.restoreGraphicsState()
    }
}

extension NSColor {
    /// A colour from a hexadecimal value such as 0xCCCCFF.
    convenience init(hex: UInt32) {
        self.init(deviceRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
