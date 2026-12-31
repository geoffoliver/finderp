import AppKit
import Testing
@testable import Finderp
@testable import FinderpCore

/// One window for all folders, with Back and Forward.
extension WindowTests.FileCommandTests {
    private typealias Folder = FolderWindowController
    private var alpha: URL { folder.appendingPathComponent("Alpha") }

    /// The app with a window on the sample folder.
    private func start(reusing: Bool = true) async throws -> (AppDelegate, FolderWindowController) {
        preferences.reusesWindow = reusing
        let app = app()
        app.openFolder(folder)
        return (app, try await arrive(folder, app))
    }
    @discardableResult private func arrive(_ url: URL, _ app: AppDelegate) async throws -> FolderWindowController {
        try await wait("never opened \(url.lastPathComponent)") { app.windows[url.path]?.tree.root.phase == .loaded && app.windows[url.path]?.window?.isVisible == true }
        return try #require(app.windows[url.path])
    }
    private func openItem(_ names: String..., in c: FolderWindowController) {
        c.content.selectedURLs = Set(c.tree.root.items.filter { names.contains($0.name) }.map(\.url))
        c.openSelection(nil)
    }
    private func close(_ app: AppDelegate) { app.windows.values.forEach { $0.window?.close() } }
    private func buttons(_ c: FolderWindowController) -> [TravelButtonView] {
        find(FolderContainerView.self, in: c.window?.contentView)?.subviews.compactMap { $0 as? TravelButtonView }.filter { !$0.isHidden } ?? []
    }

    @Test func eachFolderHasItsOwnWindowUnlessToldOtherwise() async throws {
        #expect(!preferences.reusesWindow)
        let (app, first) = try await start(reusing: false)
        openItem("Alpha", in: first)
        try await arrive(alpha, app)
        #expect(app.windows.count == 2 && buttons(first).isEmpty)
        #expect(!isEnabled(#selector(Folder.goBack(_:)), first))
        close(app)
    }

    @Test func aFolderOpensInTheSameWindow() async throws {
        let (app, first) = try await start(), window = try #require(first.window), frame = window.frame
        openItem("Alpha", in: first)
        let c = try await arrive(alpha, app)
        #expect(app.windows.keys.sorted() == [alpha.path])
        #expect(c.window === window && window.windowController === c && window.delegate === c)
        #expect(window.title == "Alpha" && window.frame == frame && names(c) == ["inner"])
        #expect(window.firstResponder === c.content.focusView)
        #expect(OpenFolders.shared.contains(alpha) && !OpenFolders.shared.contains(folder))
        // Nothing of the last folder is left in the window.
        #expect(first.window == nil && first.content.view.window == nil)
        #expect(NSApp.windowsMenu?.items.contains { $0.title == "Alpha" } == true)
        close(app)
        #expect(app.windows.isEmpty && !OpenFolders.shared.contains(alpha))
    }

    @Test func backAndForwardStayInTheWindow() async throws {
        let (app, first) = try await start(), window = first.window
        #expect(!isEnabled(#selector(Folder.goBack(_:)), first) && !isEnabled(#selector(Folder.goForward(_:)), first))
        openItem("Alpha", in: first)
        var c = try await arrive(alpha, app)
        #expect(isEnabled(#selector(Folder.goBack(_:)), c) && !isEnabled(#selector(Folder.goForward(_:)), c))
        c.goBack(nil)
        c = try await arrive(folder, app)
        #expect(c.window === window && app.windows.count == 1)
        // The folder just left is selected, to carry on from.
        try await wait("not selected") { self.selected(c) == ["Alpha"] }
        #expect(!isEnabled(#selector(Folder.goBack(_:)), c) && isEnabled(#selector(Folder.goForward(_:)), c))
        c.goForward(nil)
        c = try await arrive(alpha, app)
        #expect(c.window === window && c.history.back?.path == folder.path)
        close(app)
    }

    @Test func theEnclosingFolderAndPlacesOpenInTheSameWindow() async throws {
        let (app, first) = try await start(), window = first.window
        openItem("Alpha", in: first)
        try await arrive(alpha, app).openEnclosingFolder(nil)
        // This is a new step, so Back returns to where it was chosen.
        #expect(try await arrive(folder, app).history.back?.path == alpha.path)
        let place = NSMenuItem()
        place.representedObject = beta
        app.goToPlace(place)
        #expect(try await arrive(beta, app).window === window)
        #expect(await app.go(to: alpha.path) == nil)
        #expect(try await arrive(alpha, app).window === window)
        #expect(app.windows.count == 1)
        close(app)
    }

    @Test func aFolderOpenElsewhereComesForwardInstead() async throws {
        let (app, first) = try await start()
        app.openFolder(alpha)
        let other = try await arrive(alpha, app)
        #expect(app.windows.count == 2)
        openItem("Alpha", in: first)
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.windows.count == 2 && app.windows[folder.path] === first && app.windows[alpha.path] === other)
        #expect(first.history.back == nil)
        close(app)
    }

    @Test func severalFoldersGetWindowsOfTheirOwn() async throws {
        let (app, first) = try await start()
        openItem("Alpha", "Beta", in: first)
        try await arrive(alpha, app)
        try await arrive(beta, app)
        #expect(app.windows[folder.path] === first && app.windows.count == 3)
        close(app)
    }

    @Test func theLastOfTwoQuickChoicesWins() async throws {
        let (app, first) = try await start(), window = first.window
        first.onOpenFolder?(alpha)
        first.onOpenFolder?(beta)
        #expect(try await arrive(beta, app).window === window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.windows.keys.sorted() == [beta.path])
        close(app)
    }

    @Test func closingTheWindowMeanwhileOpensNothing() async throws {
        let (app, first) = try await start()
        first.onOpenFolder?(alpha)
        first.window?.close()
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.isEmpty)
    }

    /// Passing through a folder must not lose where its own window was.
    @Test func foldersKeepTheirOwnPlacesAndViews() async throws {
        let (app, first) = try await start(reusing: false)
        app.openFolder(alpha)
        let own = try await arrive(alpha, app), place = CGRect(x: 300, y: 180, width: 420, height: 300)
        own.window?.setFrame(place, display: false)
        own.viewAsList(nil)
        try await Task.sleep(for: .milliseconds(200))
        own.window?.close()
        preferences.reusesWindow = true
        let frame = try #require(first.window?.frame)
        openItem("Alpha", in: first)
        let c = try await arrive(alpha, app)
        #expect(c.window?.frame == frame && c.state?.viewMode == .list && c.state?.frame == place)
        c.viewAsIcons(nil)
        #expect(c.state?.frame == place)
        // Moving the window is a choice, so that is remembered.
        c.window?.setFrame(frame.offsetBy(dx: 10, dy: 0), display: false)
        #expect(c.state?.frame == frame.offsetBy(dx: 10, dy: 0))
        close(app)
    }

    @Test func aFolderNeverSeenBeforeLooksLikeTheLast() async throws {
        let (app, first) = try await start()
        first.viewAsList(nil)
        openItem("Beta", in: first)
        #expect(try await arrive(beta, app).state?.viewMode == .list)
        close(app)
    }

    @Test func aCollapsedWindowOpensToShowTheFolder() async throws {
        let (app, first) = try await start(), window = try #require(first.window as? ClassicWindow), frame = window.frame
        window.setShaded(true)
        first.openEnclosingFolder(nil)
        try await arrive(base, app)
        #expect(!window.isShaded && window.frame == frame)
        close(app)
    }

    @Test func backFollowsRenamedFoldersAndSkipsTrashedOnes() async throws {
        let (app, first) = try await start(), window = first.window
        openItem("Alpha", in: first)
        try await arrive(alpha, app).onOpenFolder?(beta)
        try await arrive(beta, app)
        let omega = folder.appendingPathComponent("Omega")
        _ = await commands.run(.rename(alpha, to: "Omega"))
        app.windows[beta.path]?.goBack(nil)
        let c = try await arrive(omega, app)
        // Renaming the folder being shown keeps the window and its history.
        _ = await commands.run(.rename(omega, to: "Alpha"))
        let again = try await arrive(alpha, app)
        #expect(again.window === window && again !== c && again.history.back?.path == folder.path && again.history.forward?.path == beta.path)
        _ = await commands.run(.trash([beta]))
        #expect(app.windows[alpha.path]?.history.forward == nil)
        close(app)
    }

    @Test func aNameBeingTypedIsKeptOnLeaving() async throws {
        let (app, first) = try await start()
        try await wait("not shown") { self.status(first) == .items(4) }
        first.content.beginRenaming(try #require(first.tree.root.items.first { $0.name == "one.txt" }).url, typed: "typed.txt")
        #expect(editor(first) != nil)
        first.onOpenFolder?(alpha)
        try await arrive(alpha, app)
        try await wait("not renamed") { (try? self.disk().contains("typed.txt")) == true }
        close(app)
    }

    @Test func theStripHasButtons() async throws {
        let (app, first) = try await start()
        #expect(buttons(first).map(\.isEnabled) == [false, false])
        openItem("Alpha", in: first)
        let c = try await arrive(alpha, app), both = buttons(c)
        #expect(both.map { $0.accessibilityLabel() } == ["Back", "Forward"] && both.map(\.isEnabled) == [true, false])
        c.window?.makeKeyAndOrderFront(nil)
        try await WindowTests.snapshot(c, "one-window")
        #expect(both[1].accessibilityPerformPress() == false)
        #expect(both[0].accessibilityPerformPress())
        let back = try await arrive(folder, app)
        #expect(buttons(back).map(\.isEnabled) == [false, true])
        try await WindowTests.snapshot(back, "one-window-back")
        // Turning the setting off hides them only when there is nowhere to go.
        preferences.reusesWindow = false
        #expect(buttons(back).count == 2)
        close(app)
        let (other, plain) = try await start()
        preferences.reusesWindow = false
        #expect(buttons(plain).isEmpty)
        close(other)
    }

    @Test func theMenuAndSettingsOfferIt() throws {
        let items = MainMenu.build().items.flatMap { $0.submenu?.items ?? [] }
        #expect(items.first { $0.action == #selector(Folder.goBack(_:)) }?.keyEquivalent == "[")
        #expect(items.first { $0.action == #selector(Folder.goForward(_:)) }?.keyEquivalent == "]")
        let pane = GeneralSettings(preferences)
        _ = pane.view
        #expect(pane.reuses.state == .off)
        pane.reuses.state = .on
        pane.reuses.sendAction(pane.reuses.action, to: pane.reuses.target)
        #expect(preferences.reusesWindow)
    }
}
