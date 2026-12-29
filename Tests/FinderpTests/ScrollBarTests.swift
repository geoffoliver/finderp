import AppKit
import Testing
@testable import Finderp
import FinderpCore
import FinderpSkin

/// Sends real mouse events through a window to its scroll bars.
extension WindowTests { @MainActor @Suite(.serialized) struct ScrollBarTests {
    final class Tall: NSView { override var isFlipped: Bool { true } }

    final class Recorder: SkinnedScroller {
        var redrawn = CGRect.null
        override func draw(_ dirtyRect: NSRect) {
            redrawn = redrawn.union(dirtyRect)
            super.draw(dirtyRect)
        }
    }

    let window: ScriptedWindow
    let scroll: SkinnedScrollView
    let bar: Recorder

    init() throws {
        _ = NSApplication.shared
        let look = SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!)
        scroll = SkinnedScrollView(document: Tall(frame: CGRect(x: 0, y: 0, width: 200, height: 3000)), look: look)
        bar = Recorder(vertical: true, look: look)
        scroll.verticalScroller = bar
        window = ScriptedWindow(frame: CGRect(x: 150, y: 150, width: 300, height: 400), content: scroll, appearance: look)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    func press(_ y: CGFloat, dragTo end: CGFloat? = nil) throws {
        func at(_ y: CGFloat) -> CGPoint { bar.convert(CGPoint(x: 8, y: y), to: nil) }
        try window.press(at(y), dragTo: end.map(at))
    }
    var offset: CGFloat { scroll.contentView.bounds.minY }

    @Test func theBarReceivesClicks() {
        for y in [5, bar.bounds.height / 2, bar.bounds.height - 20, bar.bounds.height - 5] {
            let p = bar.convert(CGPoint(x: 8, y: y), to: nil)
            let hit = window.contentView?.hitTest(p)
            #expect(hit === bar, "at \(y) got \(String(describing: hit))")
        }
        #expect(bar.isEnabled)
        window.close()
    }

    @Test func theDownArrowScrolls() throws {
        try press(bar.bounds.height - 5)
        #expect(offset > 0)
        window.close()
    }

    @Test func clickingTheTrackMovesAPage() throws {
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 2600))
        scroll.reflectScrolledClipView(scroll.contentView)
        try press(bar.bounds.height - 25)
        #expect(offset < 2600)
        window.close()
    }

    @Test func draggingTheKnobScrolls() throws {
        try press(5, dragTo: 105)
        #expect(offset > 500)
        window.close()
    }

    /// The knob is drawn differently from AppKit's, so AppKit's idea of what
    /// needs redrawing leaves pieces behind.
    @Test func movingTheKnobRedrawsTheWholeBar() {
        window.displayIfNeeded()
        CATransaction.flush()
        #expect(!bar.redrawn.isNull, "never drawn at first")
        bar.redrawn = .null
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 400))
        scroll.reflectScrolledClipView(scroll.contentView)
        window.displayIfNeeded()
        CATransaction.flush()
        #expect(bar.redrawn.contains(bar.bounds), "only redrew \(bar.redrawn) of \(bar.bounds)")
        window.close()
    }
} }
