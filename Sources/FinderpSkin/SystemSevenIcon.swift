import AppKit

/// Icons in the style of System 7, drawn fresh: flat, seen from the front, with
/// black outlines. Places are on a square 32 units wide, whatever size the icon is.
@MainActor
enum SystemSevenIcon: CaseIterable {
    case folder, disk, server, computer, trash, fullTrash

    func draw(in rect: CGRect) {
        IconBrush.paint(in: rect) { b in
            switch self {
            case .folder: Self.folder(b)
            case .disk: Self.drive(b, top: 11)
            case .server: Self.server(b)
            case .computer: Self.computer(b)
            case .trash: Self.trash(b, isFull: false)
            case .fullTrash: Self.trash(b, isFull: true)
            }
        }
    }

    private typealias Shade = IconBrush.Shade
    private static let line = IconBrush.grey(0), white = IconBrush.grey(1), lilac = IconBrush.hex(0xCCCCFF)
    private static func grey(_ v: Double) -> IconBrush.Color { IconBrush.grey(v) }
    private static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGPath {
        IconBrush.shape([(x, y), (x + width, y), (x + width, y + height), (x, y + height)])
    }

    // MARK: Folder

    static func folderShape(isTiny: Bool) -> CGPath {
        isTiny ? IconBrush.shape([(4, 10), (6, 8), (12, 8), (14, 10), (26, 10), (26, 26), (4, 26)])
            : IconBrush.shape([(0, 12), (5, 7), (12, 7), (16, 11), (30, 11), (31, 12), (31, 32), (0, 32)])
    }

    private static func folder(_ b: IconBrush) {
        let shape = folderShape(isTiny: b.isTiny)
        if b.isTiny { return b.fill(shape, .flat(white), edge: line) }
        b.fill(shape, .flat(lilac), edge: line)
        // The front, with a lit top edge and a shaded side.
        b.fill(box(1, 13, 29, 18), .flat(IconBrush.hex(0xEEEEFF)))
        b.fill(box(1, 13, 29, 1), .flat(white))
        b.fill(box(29, 14, 1, 17), .flat(IconBrush.hex(0x9999FF)))
    }

    // MARK: Disks

    /// A flat drive with rounded corners and a small light.
    private static func drive(_ b: IconBrush, top: Double) {
        let height = b.isTiny ? 12.0 : 10, y = b.isTiny ? top - 1 : top, corner = b.isTiny ? 2.0 : 1
        b.fill(IconBrush.shape([(corner, y), (32 - corner, y), (32, y + corner), (32, y + height - corner), (32 - corner, y + height), (corner, y + height), (0, y + height - corner), (0, y + corner)]),
               .flat(white), edge: line)
        b.fill(b.isTiny ? box(4, y + 6, 2, 2) : box(4, y + 6, 2, 1), .flat(line))
        if !b.isTiny { b.fill(box(1, y + height - 2, 30, 1), .flat(grey(0.87))) }
    }

    /// The drive on a stalk that joins it to a cable.
    private static func server(_ b: IconBrush) {
        b.fill(box(14, 16, 4, 10), .flat(line))
        b.fill(box(0, 26, 32, 2), .flat(line))
        b.fill(box(12, 24, 8, 6), .flat(lilac), edge: line)
        drive(b, top: b.isTiny ? 9 : 10)
    }

    // MARK: Computer

    /// A small all-in-one Mac, in blocks one point wide in a 16 point icon.
    private static func computer(_ b: IconBrush) {
        b.fill(box(6, 26, 20, 4), .flat(white), edge: line)
        b.fill(box(4, 2, 24, 26), .flat(white), edge: line)
        b.fill(box(8, 6, 16, 12), .flat(lilac), edge: line)
        b.fill(box(16, 22, 6, b.isTiny ? 2 : 1), .flat(line))
    }

    // MARK: Trash

    /// A ribbed can with its lid on. A full one bulges.
    private static func trash(_ b: IconBrush, isFull: Bool) {
        let metal = Shade(from: CGPoint(x: 5, y: 0), to: CGPoint(x: 27, y: 0), stops: [(0, grey(0.6)), (0.25, grey(0.95)), (0.5, grey(0.75)), (1, grey(0.38))])
        let left = isFull ? 3.0 : 6, right = 32 - left
        let body = isFull ? IconBrush.shape([(7, 6), (25, 6), (27, 10), (right, 15), (right, 23), (27, 29), (25, 32), (7, 32), (5, 29), (left, 23), (left, 15), (5, 10)])
            : box(left, 6, right - left, 26)
        b.fill(body, metal, edge: line)
        let ribs: [(Double, Double)] = b.isTiny ? [(12, 0.5), (18, 0.4)] : [(10, 0.5), (15, 0.45), (20, 0.35)]
        for (x, tone) in ribs {
            // Ribs lean out with the sides.
            let bend = isFull ? (x < 14 ? -2.0 : x > 17 ? 2 : 0) : 0
            b.line([(x + 0.5, 10.5), (x + 0.5 + bend, 18.5), (x + 0.5, 27.5)], grey(tone), width: 1.2)
        }
        b.fill(b.isTiny ? box(12, 0, 8, 4) : box(13, 1, 6, 3), .flat(grey(0.85)), edge: line)
        b.fill(box(4, b.isTiny ? 2 : 3, 24, 4), metal, edge: line)
    }
}
