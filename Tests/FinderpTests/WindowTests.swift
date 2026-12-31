import AppKit
import Testing
@testable import Finderp

/// Tests that use real windows. They take turns, so that one cannot disturb another.
@MainActor @Suite(.serialized) enum WindowTests {
    /// Saves a picture if FINDERP_SNAPSHOTS names a folder.
    static func snapshot(_ c: NSWindowController, _ name: String) async throws {
        guard let out = ProcessInfo.processInfo.environment["FINDERP_SNAPSHOTS"], let content = c.window?.contentView else { return }
        // Ordinary windows draw their background outside their contents.
        let view = c.window is ClassicWindow ? content : content.superview ?? content
        // Lets icons arrive.
        try await Task.sleep(for: .milliseconds(700))
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
    }
}

/// Hands out prepared events while the mouse is being tracked. AppKit's own
/// tracking stops the run loop the tests are in, which silently ends them.
final class ScriptedWindow: ClassicWindow {
    private var script: [NSEvent] = []
    /// Whether clicks find it already active. Tests cannot count on being the active app.
    var isActiveForClicks = true
    override func wasActive(before event: NSEvent) -> Bool { isActiveForClicks }
    var isMainForMenus = false
    override var isMainWindow: Bool { isMainForMenus || super.isMainWindow }
    /// Called before the button is let go.
    var beforeRelease: (() -> Void)?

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

    override func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? {
        if script.count == 1 { beforeRelease?() }
        return script.isEmpty ? nil : script.removeFirst()
    }
    override func nextEvent(matching mask: NSEvent.EventTypeMask, until: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        nextEvent(matching: mask)
    }
}
