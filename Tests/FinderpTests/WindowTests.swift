import AppKit
import Testing
@testable import Finderp

/// Tests that use real windows. They take turns, so that one cannot disturb another.
@MainActor @Suite(.serialized) enum WindowTests {}

/// Hands out prepared events while the mouse is being tracked. AppKit's own
/// tracking stops the run loop the tests are in, which silently ends them.
final class ScriptedWindow: ClassicWindow {
    private var script: [NSEvent] = []

    func press(_ point: CGPoint, dragTo end: CGPoint? = nil) throws {
        if let end { script.append(try mouse(.leftMouseDragged, end)) }
        script.append(try mouse(.leftMouseUp, end ?? point))
        sendEvent(try mouse(.leftMouseDown, point))
        #expect(script.isEmpty, "the click never reached a control")
        script = []
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    override func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? { script.isEmpty ? nil : script.removeFirst() }
    override func nextEvent(matching mask: NSEvent.EventTypeMask, until: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        nextEvent(matching: mask)
    }
}
