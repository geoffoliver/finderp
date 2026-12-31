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
    /// The hard shadow along the right and bottom edges.
    public var shadow: CGFloat
}

public struct SkinPalette: Sendable {
    public var window: NSColor
    public var content: NSColor
    public var text: NSColor
    public var inactiveText: NSColor
    /// Behind the names of selected items.
    public var selection: NSColor
    public var selectedText: NSColor
    public var line: NSColor
    public var list: NSColor
    public var listSorted: NSColor
    public var listLine: NSColor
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

    /// `rect` leaves out the shadow, which is drawn just outside it.
    func drawFrame(_ rect: CGRect, active: Bool)
    /// `ridges` is the space between the title bar's boxes.
    func titleLayout(_ title: String, hasIcon: Bool, in titleBar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont) -> TitleLayout
    func drawTitle(_ title: String, icon: NSImage?, in titleBar: CGRect, ridges: ClosedRange<CGFloat>, font: ResolvedFont, active: Bool)
    func drawBox(_ box: TitleBarBox, in rect: CGRect, pressed: Bool)
    /// Covers the scroll bars' corner and the window edge beside it.
    func drawGrowBox(in rect: CGRect, active: Bool)
    func drawInfoBar(in rect: CGRect, active: Bool, showsGrid: Bool)
    /// A Back or Forward button, drawn over the info bar.
    func drawTravelButton(in rect: CGRect, forward: Bool, enabled: Bool, pressed: Bool)
    func drawScroller(_ scroller: ScrollerState, in rect: CGRect, vertical: Bool, active: Bool)
    /// A list column's heading. `indent` is the space before a left-aligned title.
    func drawHeading(_ title: String, in rect: CGRect, sorted: Bool, alignment: NSTextAlignment, indent: CGFloat, font: ResolvedFont)
    /// The button above a list's scroll bar that reverses the order.
    func drawSortButton(in rect: CGRect, ascending: Bool, pressed: Bool)
    /// The mark beside a folder that can be expanded, in a space 13 wide and 12 high.
    func drawTriangle(in rect: CGRect, expanded: Bool)
    /// `sorted` is where the sorted column is, and `rowLine` the line below a row.
    func drawListBackground(in rect: CGRect, sorted: Range<CGFloat>?, rowLine: CGFloat?)
    // Icons are drawn differently at each size, so `rect` must be the size they are seen at.
    func drawFolderIcon(in rect: CGRect)
    /// A folder that is already open in a window.
    func drawOpenFolderIcon(in rect: CGRect)
    func drawDiskIcon(in rect: CGRect)
    func drawServerIcon(in rect: CGRect)
    func drawComputerIcon(in rect: CGRect)
    func drawTrashIcon(in rect: CGRect, isFull: Bool)
    /// Drawn over an icon of the same size to mark an alias.
    func drawAliasBadge(in rect: CGRect)
}

public struct TitleLayout: Equatable {
    public var icon: CGRect?
    public var text: CGRect
    /// The part of the title bar with no ridges.
    public var clear: CGRect
}

public struct ScrollerState: Equatable {
    public enum Arrow: Sendable { case back, forward }
    /// Where the knob is along the bar, or nil when everything already fits.
    public var knob: Range<CGFloat>?
    public var pressed: Arrow?
    /// Both arrows sit together at the end, each with a line before it.
    public static let arrowLength: CGFloat = 15

    public init(knob: Range<CGFloat>?, pressed: Arrow? = nil) {
        self.knob = knob
        self.pressed = pressed
    }
}

/// Draws text the same way everywhere, including the "Smooth text" choice.
@MainActor
public enum SkinText {
    public static func attributed(_ string: String, font: ResolvedFont, color: NSColor, alignment: NSTextAlignment = .left,
                                  slanted: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingMiddle
        // Tightening draws Geneva's letters on top of each other.
        style.allowsDefaultTighteningForTruncation = false
        var attributes: [NSAttributedString.Key: Any] = [.font: font.font, .foregroundColor: color, .paragraphStyle: style]
        if slanted { attributes[.obliqueness] = 0.2 }
        return NSAttributedString(string: string, attributes: attributes)
    }

    public static func lineHeight(_ font: ResolvedFont) -> CGFloat { ceil(font.font.ascender) + ceil(-font.font.descender) }

    public static func width(_ text: NSAttributedString, font: ResolvedFont) -> CGFloat {
        if !font.smooth, let width = PixelText.width(text.string, font.font) { return CGFloat(width) }
        return ceil(text.size().width)
    }

    /// Draws one line, centred vertically, shortened in the middle if needed.
    public static func drawLine(_ text: NSAttributedString, in rect: CGRect, font: ResolvedFont) {
        let height = lineHeight(font)
        let line = CGRect(x: rect.minX, y: rect.minY + floor((rect.height - height) / 2), width: rect.width, height: height)
        guard text.length > 0, let context = NSGraphicsContext.current, !drawPixels(text, in: line, font: font, context.cgContext) else { return }
        text.draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// False if the text needs ordinary drawing.
    private static func drawPixels(_ text: NSAttributedString, in line: CGRect, font: ResolvedFont, _ context: CGContext) -> Bool {
        guard !font.smooth, PixelText.width(text.string, font.font) != nil else { return false }
        let attributes = text.attributes(at: 0, effectiveRange: nil)
        let string = PixelText.shortened(text.string, font.font, to: Int(line.width))
        guard let raster = PixelText.raster(string, font.font, slanted: attributes[.obliqueness] != nil) else { return false }
        let spare = max(0, line.width - CGFloat(raster.width))
        let x = switch (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment {
        case .center: floor(spare / 2)
        case .right: spare
        default: CGFloat(0)
        }
        context.saveGState()
        context.translateBy(x: line.minX.rounded() + x, y: line.minY.rounded())
        let color = attributes[.foregroundColor] as? NSColor ?? .black
        for run in raster.runs {
            context.setFillColor(color.withAlphaComponent(run.alpha).cgColor)
            context.fill(run.rects)
        }
        context.restoreGState()
        return true
    }
}

extension NSColor {
    /// A colour from a hexadecimal value such as 0xCCCCFF.
    convenience init(hex: UInt32) {
        self.init(deviceRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
