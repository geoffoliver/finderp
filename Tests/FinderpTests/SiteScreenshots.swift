import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// Looks active though the tests run in the background.
final class ActiveWindow: ClassicWindow {
    override var looksActive: Bool { true }
}

/// Makes the web page's pictures, from an invented folder. Runs only if
/// FINDERP_SITE names the folder to put them in.
extension WindowTests.FileCommandTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FINDERP_SITE"] != nil)) func picturesForTheWebPage() async throws {
        // The app's own icons, which tests do not have.
        IconStore.shared.pictures = IconPictures(folder: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../icons").standardized)
        let top = base.appendingPathComponent("Summer Project")
        let files: [(String, Int, Double)] = [
            ("Drawings/Front.png", 184_000, 3), ("Drawings/Side.png", 143_000, 3), ("Drawings/Old/First.png", 91_000, 40), ("Letters/To Alice.txt", 2100, 12),
            ("Letters/To Ben.txt", 1800, 9), ("Music/Theme.aiff", 5_400_000, 20), ("Photos/Beach.jpg", 880_000, 30), ("Budget.csv", 6400, 5),
            ("Read Me.txt", 1200, 45), ("Plan.pdf", 212_000, 7), ("Postcard.jpg", 640_000, 2), ("Shopping List.txt", 700, 1.2),
        ]
        for (name, size, days) in files {
            let url = top.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: size).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86400)], ofItemAtPath: url.path)
        }
        try TagStore.write(.init(tags: [.init(name: "Red", color: 6)]), to: top.appendingPathComponent("Plan.pdf"))
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FINDERP_SITE"]!)
        func save(_ name: String, _ mode: ViewMode, _ size: CGSize, expanded: [String]? = nil, choose: [String] = [], isPopUp: Bool = false) async throws {
            var state = FolderViewState(frame: CGRect(origin: CGPoint(x: 120, y: 200), size: size), viewMode: mode)
            state.expandedFolders = expanded
            let c = FolderWindowController(folder: top, state: state, look: look, preferences: preferences, commands: commands,
                                           takingOver: ActiveWindow(frame: state.frame, content: NSView(), appearance: look))
            open.append(c)
            c.window?.makeKeyAndOrderFront(nil)
            try await wait("never loaded") { c.tree.root.phase == .loaded && !c.tree.isBusy }
            if isPopUp { c.viewAsPopUpWindow(nil) }
            pick(choose, in: c)
            try await Task.sleep(for: .milliseconds(1200))
            let view = try #require(c.window?.contentView)
            find(FolderContainerView.self, in: view)?.space = DiskSpace(available: 1_200_000_000, used: 2_900_000_000)
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
            c.window?.close()
        }
        try await save("icons", .icons, CGSize(width: 470, height: 330), choose: ["Drawings"])
        try await save("list", .list, CGSize(width: 640, height: 330), expanded: ["Drawings", "Letters"], choose: ["Plan.pdf"])
        try await save("small", .smallIcons, CGSize(width: 440, height: 190))
        try await save("popup", .icons, CGSize(width: 470, height: 250), isPopUp: true)
        look.choose("system7")
        try await save("icons-system7", .icons, CGSize(width: 470, height: 330), choose: ["Drawings"])
        try await save("list-system7", .list, CGSize(width: 640, height: 330), expanded: ["Drawings", "Letters"], choose: ["Plan.pdf"])
        try await save("popup-system7", .icons, CGSize(width: 470, height: 250), isPopUp: true)
    }

    private func pick(_ names: [String], in c: FolderWindowController) {
        c.content.selectedURLs = Set(c.tree.visibleNodes.compactMap(\.item).filter { names.contains($0.url.lastPathComponent) }.map(\.url))
    }
}
