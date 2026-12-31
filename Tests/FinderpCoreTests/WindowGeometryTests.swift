import Foundation
import Testing
@testable import FinderpCore

@Suite struct WindowGeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func shadeAndRestoreReturnsTheExactFrame() {
        for frame in [CGRect(x: 10, y: 20, width: 300, height: 400), CGRect(x: 0, y: -300, width: 300, height: 400), CGRect(x: 900, y: 500, width: 301, height: 300)] {
            let shaded = WindowGeometry.shaded(frame, height: 24)
            #expect(shaded.maxY == frame.maxY)
            #expect(shaded.height == 24)
            #expect(WindowGeometry.unshaded(shaded, height: frame.height) == frame)
        }
    }
    @Test func resizeKeepsTheTopLeftAndRespectsTheMinimum() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200)
        let bigger = WindowGeometry.resized(start, dx: 50, dy: -40, minimum: CGSize(width: 150, height: 100))
        #expect(bigger == CGRect(x: 100, y: 60, width: 350, height: 240))
        let tiny = WindowGeometry.resized(start, dx: -900, dy: 900, minimum: CGSize(width: 150, height: 100))
        #expect(tiny == CGRect(x: 100, y: 200, width: 150, height: 100))
    }
    @Test func onlyTheDraggedEdgesMove() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200), minimum = CGSize(width: 150, height: 100)
        func drag(_ edges: WindowGeometry.Edges, _ dx: CGFloat = 30) -> CGRect { WindowGeometry.resized(start, dx: dx, dy: -20, edges: edges, minimum: minimum) }
        #expect(drag(.left) == CGRect(x: 130, y: 100, width: 270, height: 200))
        #expect(drag(.left, 900) == CGRect(x: 250, y: 100, width: 150, height: 200))
        #expect(drag(.right) == CGRect(x: 100, y: 100, width: 330, height: 200))
        #expect(drag(.bottom) == CGRect(x: 100, y: 80, width: 300, height: 220))
        #expect(drag([.left, .bottom]) == CGRect(x: 130, y: 80, width: 270, height: 220))
    }
    @Test func framesFromAMissingDisplayComeBackOnScreen() {
        let lost = CGRect(x: 3000, y: 2000, width: 300, height: 200)
        let fixed = WindowGeometry.reachable(lost, titleHeight: 24, screens: [screen])
        #expect(screen.contains(fixed))
        #expect(fixed.size == lost.size)
    }
    @Test func reachableFramesAreLeftAlone() {
        let partly = CGRect(x: -200, y: -100, width: 300, height: 200)
        #expect(WindowGeometry.reachable(partly, titleHeight: 24, screens: [screen]) == partly)
    }
    @Test func titleBarAboveTheScreenComesDown() {
        let high = CGRect(x: 100, y: 700, width: 300, height: 200)
        #expect(WindowGeometry.reachable(high, titleHeight: 24, screens: [screen]).maxY == 800)
    }
    @Test func zoomFitsContentAndStaysOnScreen() {
        let frame = CGRect(x: 800, y: 300, width: 200, height: 200)
        let z = WindowGeometry.zoomed(frame, ideal: CGSize(width: 500, height: 2000), minimum: CGSize(width: 100, height: 100), screen: screen)
        #expect(z == CGRect(x: 500, y: 0, width: 500, height: 800))
        let small = WindowGeometry.zoomed(CGRect(x: 10, y: 300, width: 200, height: 200), ideal: CGSize(width: 50, height: 150), minimum: CGSize(width: 100, height: 100), screen: screen)
        #expect(small == CGRect(x: 10, y: 350, width: 100, height: 150))
    }
    /// Widths measured from a recording of Mac OS 9, in which the window was 549 wide.
    @Test func zoomStepsMatchMacOS9() {
        let icon = CGRect(x: 100, y: 500, width: 32, height: 32), window = CGRect(x: 400, y: 100, width: 549, height: 445)
        let steps = WindowGeometry.zoomSteps(from: icon, to: window)
        #expect(steps.count == 6)
        for (step, measured) in zip(steps, [101, 127, 167, 220, 296, 403]) { #expect(abs(step.width - CGFloat(measured)) <= 5) }
    }
    @Test func pathsLeadUpToTheirDisk() {
        func names(_ path: String) -> [String] { FolderPath.hierarchy(of: URL(fileURLWithPath: path)).map(\.path) }
        #expect(names("/Users/me/Work") == ["/Users/me/Work", "/Users/me", "/Users", "/", "/Volumes"])
        #expect(names("/Volumes/Share/Files") == ["/Volumes/Share/Files", "/Volumes/Share", "/Volumes"])
        #expect(names("/") == ["/", "/Volumes"])
        #expect(names("/Volumes") == ["/Volumes"])
    }
    @Test func theComputerIsAboveEveryDisk() {
        func above(_ path: String) -> String? { FolderPath.enclosing(URL(fileURLWithPath: path))?.path }
        #expect(above("/Users/x") == "/Users")
        #expect(above("/") == "/Volumes" && above("/Volumes/Share") == "/Volumes")
        #expect(above("/Volumes/Share/a") == "/Volumes/Share")
        #expect(above("/Volumes") == nil)
        #expect(FolderPath.hierarchy(of: URL(fileURLWithPath: "/Volumes/Share/a")).map(\.path) == ["/Volumes/Share/a", "/Volumes/Share", "/Volumes"])
        #expect(FolderPath.hierarchy(of: FolderPath.computer).map(\.path) == ["/Volumes"])
    }
}

@Suite struct PopUpGeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    func place(_ x: CGFloat, open: Bool = true, size: CGSize = CGSize(width: 400, height: 300), on screen: CGRect? = nil) -> WindowGeometry.PopUp {
        WindowGeometry.popUp(tabX: x, tab: CGSize(width: 111, height: 19), inset: 2, window: size, isOpen: open, screen: screen ?? self.screen)
    }

    @Test func standsOnTheBottomOfTheScreen() {
        #expect(place(102) == WindowGeometry.PopUp(frame: CGRect(x: 100, y: 0, width: 400, height: 300), tabOffset: 2, tabX: 102))
        #expect(place(102, open: false) == WindowGeometry.PopUp(frame: CGRect(x: 102, y: 0, width: 111, height: 19), tabOffset: 0, tabX: 102))
        let above = CGRect(x: -500, y: 700, width: 800, height: 600)
        #expect(place(-400, on: above).frame == CGRect(x: -402, y: 700, width: 400, height: 300))
    }
    /// The tab stays where it is, and the window slides along behind it.
    @Test func opensWhollyOnTheScreen() {
        let p = place(800)
        #expect(p.frame.maxX == 1000 && p.tabX == 800 && p.frame.minX + p.tabOffset == 800)
        #expect(place(0).frame.minX == 0 && place(-50).tabX == 2)
        #expect(place(990, open: false).frame.maxX <= 1000)
        #expect(place(990).tabX == place(990, open: false).tabX)
    }
    @Test func isNoTallerOrWiderThanTheScreen() {
        let p = place(100, size: CGSize(width: 3000, height: 3000))
        #expect(p.frame.width == 1000 && p.frame.minX == 0 && p.frame.height < 700 && p.tabX == 100)
    }
    @Test func newTabsTakeTheFirstFreePlace() {
        #expect(WindowGeometry.freeTabX(width: 100, taken: [], screen: screen, inset: 2) == 2)
        #expect(WindowGeometry.freeTabX(width: 100, taken: [2...112], screen: screen, inset: 2) == 116)
        // Too narrow a gap is passed over.
        #expect(WindowGeometry.freeTabX(width: 100, taken: [150...300, 2...112], screen: screen, inset: 2) == 304)
        #expect(WindowGeometry.freeTabX(width: 100, taken: [0...999], screen: screen, inset: 2) == 2)
    }
}

@Suite struct PopUpDragTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    /// A window 400 by 300 with its left edge at 100 and its tab 50 further along. The pointer starts 9 below its top.
    func drag(top: CGFloat, isWindow: Bool = false) -> PopUpDrag {
        PopUpDrag(left: 100, top: top, pointer: CGPoint(x: 160, y: top - 9), tabOffset: 50, tabHeight: 19, height: 300, screen: screen, isWindow: isWindow)
    }

    @Test func aClosedTabMovesSideways() {
        var d = drag(top: 19)
        #expect(d.move(to: CGPoint(x: 260, y: 5), screen: screen) == .closed(tabX: 250))
        #expect(d.move(to: CGPoint(x: 60, y: 14), screen: screen) == .closed(tabX: 50))
    }
    @Test func aClosedTabPulledPartOfTheWayUpOpensThere() {
        var d = drag(top: 19)
        #expect(d.move(to: CGPoint(x: 160, y: 91), screen: screen) == .raised(tabX: 150, height: 100))
        #expect(d.move(to: CGPoint(x: 160, y: 14), screen: screen) == .closed(tabX: 150))
    }
    @Test func aRaisedTabDoesNotFollowThePointerSideways() {
        var d = drag(top: 19)
        _ = d.move(to: CGPoint(x: 260, y: 10), screen: screen)
        #expect(d.move(to: CGPoint(x: 400, y: 91), screen: screen) == .raised(tabX: 250, height: 100))
    }
    @Test func pulledClearOfTheBottomItIsAWindow() {
        var d = drag(top: 300)
        #expect(d.move(to: CGPoint(x: 160, y: 295), screen: screen) == .raised(tabX: 150, height: 300))
        #expect(d.move(to: CGPoint(x: 170, y: 311), screen: screen) == .window(left: 110, top: 320))
        // It stays one until it is back at the bottom.
        #expect(d.move(to: CGPoint(x: 180, y: 91), screen: screen) == .window(left: 120, top: 100))
        #expect(d.move(to: CGPoint(x: 180, y: 15), screen: screen) == .closed(tabX: 170))
        #expect(d.move(to: CGPoint(x: 180, y: 91), screen: screen) == .window(left: 120, top: 100))
    }
    @Test func aWindowBecomesATabNearTheBottom() {
        var d = drag(top: 500, isWindow: true)
        #expect(d.move(to: CGPoint(x: 160, y: 16), screen: screen) == .window(left: 100, top: 25))
        #expect(d.move(to: CGPoint(x: 160, y: 15), screen: screen) == .closed(tabX: 150))
    }
    @Test func anotherScreenHasItsOwnBottom() {
        let beside = CGRect(x: 1000, y: -200, width: 800, height: 600)
        var d = drag(top: 19)
        #expect(d.move(to: CGPoint(x: 1160, y: -190), screen: beside) == .closed(tabX: 1150))
        #expect(d.move(to: CGPoint(x: 1160, y: -109), screen: beside) == .raised(tabX: 1150, height: 100))
        d = drag(top: 19)
        #expect(d.move(to: CGPoint(x: 1160, y: -109), screen: beside) == .raised(tabX: 1150, height: 100))
    }
}

@Suite struct PopUpPlacingTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    let tab = CGSize(width: 100, height: 19)

    @Test func theTabCanBePartOfTheWayAlong() {
        func place(_ x: CGFloat, offset: CGFloat, width: CGFloat = 400) -> WindowGeometry.PopUp {
            WindowGeometry.popUp(tabX: x, tab: tab, inset: 2, offset: offset, window: CGSize(width: width, height: 300), isOpen: true, screen: screen)
        }
        #expect(place(150, offset: 50).frame.minX == 100)
        #expect(place(20, offset: 50).frame.minX == 0 && place(20, offset: 50).tabOffset == 20)
        // The tab never sticks out past the window.
        #expect(place(500, offset: 350).tabOffset == 298 && place(500, offset: 0).tabOffset == 2)
    }

    @Test func aTabSlidesToTheNearestFreePlace() {
        func near(_ x: CGFloat, _ taken: [ClosedRange<CGFloat>]) -> CGFloat { WindowGeometry.nearestTabX(x, width: 100, taken: taken, screen: screen, inset: 2) }
        #expect(near(300, []) == 300 && near(300, [100...200]) == 300)
        #expect(near(180, [100...200]) == 204)
        #expect(near(20, [110...210]) == 6 && near(120, [110...210]) == 214)
        #expect(near(40, [50...150]) == 154, "there is no room on the left")
        #expect(near(210, [100...200, 250...350]) == 354)
        #expect(near(300, [0...1000]) == 300, "there is no room at all")
        #expect(near(-30, []) == 2 && near(990, []) == 898)
    }

    /// A window with its tab 50 along.
    private func grip(_ dx: CGFloat, _ dy: CGFloat, left: Bool, from start: CGRect = CGRect(x: 100, y: 0, width: 400, height: 300)) -> WindowGeometry.PopUp {
        WindowGeometry.gripped(start, tabOffset: 50, tabWidth: 100, inset: 2, dx: dx, dy: dy, left: left, minimum: CGSize(width: 180, height: 120), screen: screen)
    }
    @Test func theRightGripLeavesTheLeftEdgeAndTheTab() {
        #expect(grip(60, 40, left: false) == .init(frame: CGRect(x: 100, y: 0, width: 460, height: 340), tabOffset: 50, tabX: 150))
        #expect(grip(-900, -900, left: false).frame == CGRect(x: 100, y: 0, width: 180, height: 120))
        #expect(grip(900, 900, left: false).frame == CGRect(x: 100, y: 0, width: 900, height: 660))
    }
    @Test func theLeftGripLeavesTheRightEdge() {
        #expect(grip(-60, 40, left: true) == .init(frame: CGRect(x: 40, y: 0, width: 460, height: 340), tabOffset: 110, tabX: 150))
        #expect(grip(30, 0, left: true) == .init(frame: CGRect(x: 130, y: 0, width: 370, height: 300), tabOffset: 20, tabX: 150))
        // Then the edge takes the tab with it.
        #expect(grip(148, 0, left: true) == .init(frame: CGRect(x: 248, y: 0, width: 252, height: 300), tabOffset: 2, tabX: 250))
        #expect(grip(-900, 0, left: true).frame == CGRect(x: 0, y: 0, width: 500, height: 300))
    }

    @Test func theOutlineHasTheShapeOfTheTab() {
        let lines = WindowGeometry.popUpOutline(CGRect(x: 100, y: 0, width: 400, height: 300), tabOffset: 50, tab: tab)
        func covers(_ x: CGFloat, _ y: CGFloat) -> Bool { lines.contains { $0.contains(CGPoint(x: x + 0.5, y: y + 0.5)) } }
        #expect(covers(200, 299) && covers(150, 290) && covers(249, 290))
        #expect(covers(100, 280) && covers(499, 280) && covers(100, 100) && covers(499, 100) && covers(300, 0))
        #expect(!covers(120, 299) && !covers(200, 280) && !covers(300, 150))
    }
}
