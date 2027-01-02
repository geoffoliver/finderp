import AppKit
import Testing
@testable import Finderp
import FinderpSkin

extension WindowTests { @MainActor @Suite struct ShadeMessageTests {
    private final class Heard { var messages: [(ShadeMessage, [String: Any], CGFloat)] = [] }

    private func window() -> ClassicWindow {
        _ = NSApplication.shared
        return ClassicWindow(frame: CGRect(x: 100, y: 100, width: 400, height: 300), content: NSView(), appearance: SkinAppearance(defaults: UserDefaults(suiteName: "FinderpTests-\(UUID())")!))
    }

    private func listen(to w: ClassicWindow, _ body: () -> Void) -> [(ShadeMessage, [String: Any], CGFloat)] {
        let heard = Heard()
        ShadeMessage.send = { [weak w] in heard.messages.append(($0, $1, w?.frame.height ?? 0)) }
        defer { ShadeMessage.send = nil }
        body()
        return heard.messages
    }

    @Test(arguments: [true, false]) func saysSoBeforeAndAfter(isPopUp: Bool) throws {
        let w = window()
        w.orderFront(nil)
        defer { w.close() }
        if isPopUp { w.becomePopUp() }
        let open = w.frame.height
        for shaded in [true, false] {
            let heard = listen(to: w) { w.setShaded(shaded) }
            #expect(heard.map(\.0) == [.willChange, .changed])
            #expect(heard.first?.2 == (shaded ? open : w.shadedHeight) || isPopUp)
            #expect(heard.last?.2 == w.frame.height)
            for (_, contents, _) in heard {
                #expect(contents["WindowID"] as? Int == w.windowNumber)
                #expect(contents["ProcessID"] as? Int == Int(getpid()))
                #expect(contents["OldState"] as? Int == (shaded ? 0 : 1))
                #expect(contents["NewState"] as? Int == (shaded ? 1 : 0))
                #expect(contents["SoundIsDue"] as? Bool == true)
                #expect(contents["SoundWasPlayed"] as? Bool == false)
            }
        }
    }

    @Test func saysNothingWithoutAChangeToSee() {
        let w = window()
        // As when windows come back at start.
        #expect(listen(to: w) { w.setShaded(true) }.isEmpty)
        w.orderFront(nil)
        defer { w.close() }
        #expect(listen(to: w) { w.setShaded(true) }.isEmpty)
    }
} }
