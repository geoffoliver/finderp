import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// When many items are dragged at once, macOS works out where each one is on
/// several threads, which asks every view around them whether it is flipped.
extension WindowTests.FileCommandTests {
    private func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views(in: $0) } }

    @Test(arguments: [ViewMode.icons, .list]) func viewsAnswerFromAnyThread(_ mode: ViewMode) async throws {
        let app = app()
        app.openFolder(folder)
        try await wait("never opened") { app.windows[self.folder.path]?.tree.root.phase == .loaded && app.windows[self.folder.path]?.window?.isVisible == true }
        let c = try #require(app.windows[folder.path]), w = try #require(c.window as? ClassicWindow)
        if mode == .list { c.viewAsList(nil) } else { c.viewAsIcons(nil) }
        c.viewAsPopUpWindow(nil)
        w.setShaded(false)
        w.contentView?.layoutSubtreeIfNeeded()
        let all = views(in: try #require(w.contentView)), expected = all.map(\.isFlipped)
        #expect(all.count > 15)
        nonisolated(unsafe) let asked = all
        let answers = await Task.detached { asked.map { ($0 as NSObject).value(forKey: "flipped") as? Bool } }.value
        #expect(answers == expected)
        app.windows.values.forEach { $0.window?.close() }
    }
}
