import AppKit

/// Icons in the style of Mac OS 8 and 9, drawn fresh. Places are on a square 32
/// units wide, whatever size the icon is.
@MainActor
enum PlatinumIcon: CaseIterable {
    case folder, disk, server, trash, fullTrash

    func draw(in rect: CGRect) {
        IconBrush.paint(in: rect) { b in
            switch self {
            case .folder: Self.folder(b)
            case .disk: Self.disk(b)
            case .server: Self.server(b)
            case .trash: Self.trash(b)
            case .fullTrash: Self.fullTrash(b)
            }
        }
    }

    private typealias Shade = IconBrush.Shade
    private static func grey(_ v: Double, _ alpha: Double = 1) -> IconBrush.Color { IconBrush.grey(v, alpha) }
    private static func hex(_ v: Int) -> IconBrush.Color { IconBrush.hex(v) }
    private static func shape(_ points: [(Double, Double)]) -> CGPath { IconBrush.shape(points) }

    /// Light falling on something round, from its left side to its right.
    private static func metal(_ left: Double, _ right: Double, dim: Double = 1) -> Shade {
        Shade(from: CGPoint(x: left, y: 0), to: CGPoint(x: right, y: 0),
              stops: [(0, 0.62), (0.28, 1), (0.42, 0.93), (0.75, 0.6), (1, 0.36)].map { ($0.0, grey($0.1 * dim)) })
    }

    // MARK: Folder

    /// A folder standing at an angle, its front facing left. Its outline is the
    /// one `drawOpenFolderIcon` fills with dots.
    private static func folder(_ b: IconBrush) {
        let line = hex(0x333366)
        b.shadow(24, 26.4, 15, 12, strength: 0.6)
        let back = shape([(2, 2), (2, 0), (5, 0), (13.6, 4.6), (14.6, 5), (15.4, 4.1), (18.4, 4.1), (22, 5.9), (25, 9), (25, 32), (21, 32), (2, 22)])
        b.fill(back, Shade(from: CGPoint(x: 2, y: 0), to: CGPoint(x: 25, y: 12), stops: [(0, hex(0x9999FF)), (1, hex(0x7777DD))]), edge: line)
        b.fill(shape([(22, 11), (25, 9), (25, 32), (22, 32)]), Shade(from: CGPoint(x: 0, y: 10), to: CGPoint(x: 0, y: 32), stops: [(0, hex(0x6666BB)), (1, hex(0x444488))]), edge: line)
        if b.isSmooth {
            // Paper showing between the back and the front.
            b.fill(shape([(3, 2.6), (4, 1.9), (22.6, 10.6), (22.6, 12.4)]), .flat(hex(0xF4F4FF)))
            b.line([(3.4, 2.2), (22.6, 11.4)], hex(0xBBBBDD), width: 0.25)
        }
        let front = shape([(0, 2), (1.8, 2), (23, 12.2), (23, 32), (21, 32), (0, 21.8)])
        b.fill(front, Shade(from: CGPoint(x: 2, y: 4), to: CGPoint(x: 20, y: 30), stops: [(0, hex(0xD6D6FF)), (0.5, hex(0xB8B8FA)), (1, hex(0x9999EE))]), edge: line)
        b.line([(0.5, 3), (0.5, 20.5)], hex(0x5555AA))
        // Light catching the top edge and the near corner.
        if b.isTiny {
            b.line([(3, 5), (19, 13)], hex(0xEEEEFF))
        } else {
            b.line([(1.5, 3.9), (21.4, 13.6)], hex(0xEEEEFF), width: 0.8)
            b.line([(21.4, 13.9), (21.4, 29.8)], hex(0x8888DD), width: 0.6)
            b.line([(1.4, 4.4), (1.4, 20.6)], hex(0xE4E4FF), width: 0.5)
        }
    }

    // MARK: Network drive

    /// A drive on a stalk that joins it to a cable.
    private static func server(_ b: IconBrush) {
        let line = grey(0.2), soft = grey(0.36)
        // The two halves of the cable meet under the stalk.
        let cable = Shade(from: CGPoint(x: 0, y: 28), to: CGPoint(x: 0, y: 31), stops: [(0, soft), (0.5, grey(0.62)), (1, grey(0.15))])
        if b.isTiny {
            b.line([(0, 29), (11, 29)], soft)
            b.line([(0, 31), (11, 31)], line)
            b.line([(20, 29), (31, 29)], soft)
            b.line([(20, 31), (31, 31)], line)
        } else {
            b.fill(shape([(0, 31), (14, 31), (14, 32), (0, 32)]), .flat(grey(0, 0.3)))
            b.fill(shape([(18, 31), (32, 31), (32, 32), (18, 32)]), .flat(grey(0, 0.3)))
            b.fill(shape([(0, 28), (12.5, 28), (14, 26), (16, 26), (16, 28.4), (13.6, 31), (0, 31)]), cable, edge: line, edgeWidth: 0.5)
            b.fill(shape([(32, 28), (19.5, 28), (18, 26), (16, 26), (16, 28.4), (18.4, 31), (32, 31)]), cable, edge: line, edgeWidth: 0.5)
        }
        // The stalk, then the joint around it.
        b.fill(shape([(13, 17), (19, 17), (19, 21), (13, 21)]), metal(12, 19, dim: 0.8), edge: line, edgeWidth: 0.7)
        if !b.isTiny { b.fill(shape([(13, 21), (20, 21), (20, 27), (13, 27)]), .flat(grey(0, 0.3))) }
        b.fill(shape(b.isTiny ? [(12, 20), (20, 20), (20, 32), (12, 32)] : [(12, 20), (19, 20), (19, 26), (12, 26)]), metal(12, 19), edge: soft, edgeWidth: 0.8)
        // The drive casts a thin shadow.
        if !b.isTiny { b.fill(shape([(1, 17), (31.5, 17), (31.5, 19), (1, 19)]), .flat(grey(0, 0.3))) }
        drive(b, right: 31, down: 0)
    }

    // MARK: Hard disk

    /// The same drive standing on the ground, and a little narrower.
    private static func disk(_ b: IconBrush) {
        let right = b.isTiny ? 28.0 : 29, down = b.isTiny ? 12.0 : 13
        // A soft shadow, below and spreading to the right.
        b.shadow(right - 2, 28.4, 10, 11, strength: 0.75)
        b.fill(shape([(2, 18 + down), (right - 2, 18 + down), (right - 2, 32), (2, 32)]), .flat(grey(0, 0.3)))
        drive(b, right: right, down: down)
    }

    /// A drive 10 units high, its top sloping away from a bright front edge.
    private static func drive(_ b: IconBrush, right: Double, down: Double) {
        func box(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> CGPath {
            shape([(left, top + down), (right, top + down), (right, bottom + down), (left, bottom + down)])
        }
        /// Light from the left.
        func light(_ stops: (at: Double, tone: Double)...) -> Shade {
            Shade(from: CGPoint(x: 1, y: 0), to: CGPoint(x: right - 1, y: 0), stops: stops.map { ($0.at, grey($0.tone)) })
        }
        let body = Shade(from: CGPoint(x: 1, y: 0), to: CGPoint(x: right, y: 0), stops: [(0, grey(0.93)), (0.3, grey(0.8)), (1, grey(0.38))])
        b.fill(shape([(0, 8 + down), (6, 2 + down), (right - 6, 2 + down), (right, 8 + down), (right, 18 + down), (0, 18 + down)]), body, edge: grey(0.2))
        let back = (b.isTiny ? 4.0 : 3) + down, front = (b.isTiny ? 8.0 : 9) + down
        b.fill(shape([(6, back), (right - 6, back), (right - 1, 8 + down), (right - 1, front), (1, front), (1, 8 + down)]),
               Shade(from: CGPoint(x: 3, y: 3 + down), to: CGPoint(x: right - 2, y: 7 + down), stops: [(0, grey(0.97)), (0.4, grey(0.78)), (1, grey(0.5))]))
        if b.isTiny {
            b.line([(3, 9 + down), (right - 3, 9 + down)], grey(0.3))
            b.line([(5, 11 + down), (5, 11 + down)], hex(0x00BB00))
            b.line([(5, 13 + down), (5, 13 + down)], hex(0xDD0000))
            return
        }
        b.fill(box(1, 8, right - 1, 9), light((0, 1), (0.6, 0.92), (1, 0.7)))
        b.fill(box(1, 9, right - 1, 10), light((0, 0.5), (1, 0.2)))
        b.fill(box(4, 13, 6, 14), .flat(hex(0x00BB00)))
        b.fill(box(4, 14, 6, 15), .flat(hex(0xDD0000)))
        if b.isSmooth {
            b.line([(1.3, 10.4 + down), (right - 1.3, 10.4 + down)], grey(1, 0.45), width: 0.3)
            b.line([(6.4, 3.2 + down), (right - 6.4, 3.2 + down)], grey(1, 0.8), width: 0.35)
            b.line([(4.3, 13.3 + down), (5.2, 13.3 + down)], hex(0xCCFFCC), width: 0.3)
        }
    }

    // MARK: Trash

    private static let line = IconBrush.grey(0.05)

    /// Points along a curve that hangs between two places at the same height.
    private static func sag(_ left: Double, _ right: Double, _ y: Double, by depth: Double) -> [(Double, Double)] {
        (0...20).map { i in
            let t = Double(i) / 10 - 1
            return (left + (right - left) * Double(i) / 20, y + depth * (1 - t * t).squareRoot())
        }
    }

    /// A hard shadow on the ground to the right, starting behind the can.
    private static func ground(_ b: IconBrush, from x: Double, to right: Double) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x, y: 20))
        path.addLine(to: CGPoint(x: right - 5, y: 20))
        path.addQuadCurve(to: CGPoint(x: right, y: 24), control: CGPoint(x: right, y: 20.5))
        path.addQuadCurve(to: CGPoint(x: x, y: 32), control: CGPoint(x: right, y: 31.5))
        path.addLine(to: CGPoint(x: x - 10, y: 32))
        path.closeSubpath()
        b.fill(path, .flat(grey(0.13)))
    }

    /// The can below its rim: panels sunk between bright ribs.
    private static func can(_ b: IconBrush, top: Double) {
        // A tiny can starts a whole pixel in from its rim.
        let left = b.isTiny ? 2.0 : 1
        let body = shape([(left, top), (20, top), (20, 28.6)] + sag(left, 20, 28.6, by: 3.4).reversed() + [(left, 28.6)])
        b.fill(body, metal(1, 20), edge: line)
        let panels: [(Double, Double, Double)] = b.isTiny ? [(6, 8, 0.5), (10, 12, 0.62), (14, 16, 0.42)] : [(3, 4, 0.5), (7, 10, 0.68), (12, 15, 0.48), (17, 18, 0.2)]
        for (left, right, tone) in panels {
            let low = b.isTiny ? 28.0 : left > 5 && right < 16 ? 29 : 27, high = b.isTiny ? top + 4 : top + 5
            let panel = b.isSmooth ? CGPath(roundedRect: CGRect(x: left, y: high, width: right - left, height: low - high), cornerWidth: 0.5, cornerHeight: 0.5, transform: nil) : shape([(left, high), (right, high), (right, low), (left, low)])
            b.fill(panel, .flat(grey(tone)))
            if !b.isTiny { b.line([(left + 0.3, high + 0.4), (left + 0.3, low - 0.6)], grey(tone * 0.7), width: 0.6) }
        }
    }

    private static func trash(_ b: IconBrush) {
        ground(b, from: 18, to: 27.5)
        can(b, top: b.isTiny ? 6 : 10)
        if b.isTiny {
            b.fill(shape([(0, 4), (4, 2), (18, 2), (22, 4), (22, 10), (0, 10)]), metal(0, 21), edge: line)
            b.line([(9, 1), (13, 1)], line)
            b.line([(13, 3), (13, 5), (11, 5)], line)
            return
        }
        // The lid's rim hangs over the can, and its top is a shallow dome.
        b.fill(shape([(0, 5)] + sag(0, 21, 5, by: -2.6) + [(21, 11)] + sag(0, 21, 11, by: 3).reversed()), metal(0, 21), edge: line)
        b.line(sag(1.5, 19.5, 7.4, by: 2.4), grey(0.52), width: 0.6)
        if b.isSmooth {
            b.line(sag(1.5, 19.5, 8.1, by: 2.4), grey(1, 0.7), width: 0.4)
            b.fill(IconBrush.oval(3, 3.6, 9, 4.2, lean: -0.12), Shade(from: CGPoint(x: 3, y: 0), to: CGPoint(x: 12, y: 0), stops: [(0, grey(1, 0.9)), (1, grey(1, 0))]))
        }
        // The handle, a bent wire.
        let handle = [(7.5, 4.5), (8.5, 2.5), (10.5, 1.2), (13, 1.5), (14.5, 3.5), (13.8, 5.6), (12, 6.5)]
        b.line(b.isSmooth ? handle : [(8.5, 4.5), (8.5, 1.5), (9.5, 0.5), (13.5, 0.5), (15.5, 2.5), (15.5, 5.5), (13.5, 6.5)], line, width: 2)
        b.line(b.isSmooth ? handle : [(9.5, 3.5), (9.5, 1.5), (13.5, 1.5), (14.5, 2.5), (14.5, 4.5), (13.5, 5.5)], grey(0.9), width: 0.8)
        if !b.isSmooth { b.line([(10.5, 2.5), (12.5, 2.5), (13.5, 3.5)], grey(0.35)) }
    }

    /// Paper in the open can, with the lid leaning against it.
    private static func fullTrash(_ b: IconBrush) {
        ground(b, from: 24, to: 32)
        let paper = Shade(from: CGPoint(x: 3, y: 2), to: CGPoint(x: 19, y: 11), stops: [(0, grey(1)), (0.5, grey(0.95)), (1, grey(0.78))])
        can(b, top: 10)
        if b.isTiny {
            b.fill(shape([(3, 2), (9, 0), (13, 8), (3, 8)]), paper, edge: line)
            b.fill(shape([(11, 4), (15, 0), (19, 4), (19, 8), (11, 8)]), paper, edge: line)
            b.fill(shape([(0, 6), (22, 6), (22, 12), (0, 12)]), metal(0, 21), edge: line)
        } else {
            b.fill(IconBrush.oval(0, 3, 21, 9), .flat(grey(0.16)), edge: line)
            // A sheet standing up, then a longer one lying across it.
            b.fill(shape([(3, 2.5), (6.5, 0), (10, 3), (11, 12), (4, 12)]), paper, edge: line, edgeWidth: 0.5)
            b.fill(shape([(7, 11), (14.5, 0.5), (17.5, 0.5), (19.5, 5), (14, 13), (8, 13)]), paper, edge: line, edgeWidth: 0.5)
            b.line([(11, 9.5), (15.5, 3.5)], grey(0.5), width: 0.4)
            if b.isSmooth {
                b.line([(12.8, 9.9), (17, 4.3)], grey(0.5), width: 0.4)
                b.line([(4.6, 5), (8.4, 4.2)], grey(0.55), width: 0.4)
                b.line([(4.8, 6.6), (8.4, 5.8)], grey(0.55), width: 0.4)
            }
            // The front of the rim, over the paper.
            b.fill(shape([(0, 7)] + sag(0, 21, 7, by: 4.6) + [(21, 11)] + sag(0, 21, 11, by: 3.4).reversed()), metal(0, 21), edge: line, edgeWidth: 0.6)
        }
        // The lid, seen from above, with its handle.
        b.fill(IconBrush.oval(14.5, 11.5, 11.5, 20.5, lean: -0.16), metal(13, 27), edge: line)
        if b.isTiny {
            b.line([(21, 19), (23, 21), (21, 23)], grey(0.2))
            return
        }
        b.line([(16.8, 17), (17, 21.5), (18.4, 26.5), (20.4, 29.5)], grey(0.55), width: 0.5)
        if b.isSmooth { b.fill(IconBrush.oval(17.4, 13.6, 5, 9, lean: -0.16), Shade(from: CGPoint(x: 17, y: 0), to: CGPoint(x: 22.4, y: 0), stops: [(0, grey(1, 0.9)), (1, grey(1, 0))])) }
        let handle = [(21.5, 18.5), (24, 18.2), (25.6, 20), (25.8, 22.8), (24.2, 24.5), (21.8, 23.8)]
        b.line(b.isSmooth ? handle : [(21.5, 17.5), (24.5, 17.5), (26.5, 19.5), (26.5, 23.5), (24.5, 25.5), (21.5, 24.5)], line, width: 1.9)
        b.line(b.isSmooth ? handle : [(22.5, 18.5), (24.5, 18.5), (25.5, 19.5), (25.5, 23.5), (24.5, 24.5), (22.5, 23.5)], grey(0.9), width: 0.75)
        if !b.isSmooth { b.line([(22.5, 19.5), (24.5, 20.5), (24.5, 22.5)], grey(0.35)) }
    }
}
