import AppKit
import FinderpCore
import FinderpSkin
import Quartz
import SystemConfiguration

/// One open folder. When another opens in the same window, a new controller takes
/// the window over from this one.
final class FolderWindowController: NSWindowController, NSWindowDelegate {
    let folder: URL
    var onOpen: (([FileItem]) -> Void)?
    var onOpenFolder: ((URL) -> Void)?
    /// Opens items with an application, or asks which if it is nil.
    var onOpenWith: (([FileItem], URL?) -> Void)?
    var onInfo: (([URL]) -> Void)?
    var onClose: (() -> Void)?
    /// A drag was held over a folder here.
    var onSpring: ((URL) -> Void)?
    var onDragEnter: (() -> Void)?
    /// Something was dropped here.
    var onReceive: (() -> Void)?
    var onStateChange: ((FolderViewState) -> Void)?
    var onGoBack: (() -> Void)?
    var onGoForward: (() -> Void)?
    /// The folders this window has shown.
    var history: FolderHistory { didSet { showTravel() } }
    /// Where this folder's own window was, and where the window it opened in is.
    /// Its own place is kept until the window is moved.
    private var visit: (own: CGRect, window: CGRect)?

    private let look: SkinAppearance
    private let preferences: Preferences
    private let commands: FileCommands
    let tree: FolderTree
    private var model: FolderModel { tree.root }
    private let container: FolderContainerView
    private let drop: DropHandler
    private(set) var content: any FolderContent
    private var viewMode: ViewMode
    private let desk: IconDesk
    private var columnWidths: [String: Double]?
    private var savedExpansion: [String]
    private var awaited: Awaited?
    /// The disk whose space the strip shows.
    private var measured: URL?
    private var observers: [any NSObjectProtocol] = []
    private var diskObservers: [any NSObjectProtocol] = []

    private var classicWindow: ClassicWindow? { window as? ClassicWindow }

    init(folder: URL, state: FolderViewState, look: SkinAppearance, preferences: Preferences, commands: FileCommands = .shared, loader: DirectoryLoader? = nil,
         takingOver existing: ClassicWindow? = nil) {
        self.folder = folder
        history = FolderHistory(folder)
        visit = existing.map { (state.frame, $0.expandedFrame) }
        drop = DropHandler(folder: folder, trash: commands.trash)
        self.commands = commands
        self.look = look
        self.preferences = preferences
        viewMode = state.viewMode
        columnWidths = state.columnWidths
        savedExpansion = state.expandedFolders ?? []
        let loader = loader ?? DirectoryLoader(trash: commands.trash)
        tree = FolderTree(root: FolderModel(url: folder, sortOrder: state.sort, loader: loader), expanded: savedExpansion, loader: loader)
        tree.showsExpanded = state.viewMode == .list
        desk = IconDesk(folder: folder, places: IconPlaces(arrangement: state.arrangement ?? .sorted, places: state.iconPlaces ?? [:]))
        content = Self.makeContent(state.viewMode, look: look, preferences: preferences, sort: state.sort, widths: state.columnWidths, desk: desk)
        container = FolderContainerView(look: look)
        let window = existing ?? ClassicWindow(frame: state.frame, content: container, appearance: look)
        existing?.replaceContent(container)
        super.init(window: window)
        window.title = title(of: folder)
        window.titleIcon = titleIcon(of: folder)
        window.titleMenu = { [weak self] in self?.pathMenu() ?? NSMenu() }
        window.delegate = self
        window.idealContentSize = { [weak self] in
            guard let self else { return .zero }
            let size = content.idealSize
            return CGSize(width: size.width, height: size.height + look.skin.metrics.infoBarHeight)
        }
        window.onShadeChange = { [weak self] in
            guard let self else { return }
            // Nothing should be typed where it cannot be seen.
            if classicWindow?.isShaded == true { content.renamer.end(commit: true) }
            showTravel()
            stateChanged()
        }
        window.collapsesOnDoubleClick = { [preferences] in preferences.collapsesOnDoubleClick }
        window.undoHandler = self
        container.onBack = { [weak self] in self?.goBack(nil) }
        container.onForward = { [weak self] in self?.goForward(nil) }
        container.onRetry = { [weak self] in self?.tree.retry() }
        window.drop = drop
        window.isDropTarget = false
        // A closed tab takes things too.
        drop.canReceive = { [weak self] in self?.isReady ?? false }
        drop.onTarget = { [weak self] folder, item in
            self?.content.dropTarget = item?.url
            self?.container.isDropTarget = folder != nil && item == nil
            self?.classicWindow?.isDropTarget = folder != nil && item == nil
        }
        drop.onDrop = { [weak self] action, urls, folder in
            self?.onReceive?()
            self?.receive(urls, action, into: folder)
        }
        drop.onPromises = { [weak self] promises, folder in
            self?.onReceive?()
            self?.receive(promises, into: folder)
        }
        drop.onEnter = { [weak self] in self?.onDragEnter?() }
        drop.onSpring = { [weak self] in self?.onSpring?($0) }
        drop.springDelay = { [preferences] in preferences.springsFolders ? preferences.springDelay : nil }
        install(content)
        tree.onChange = { [weak self] in self?.modelChanged() }
        tree.showsHidden = preferences.showsHiddenFiles
        chooseSizes()
        tree.onDeepLimit = { NSSound.beep() }
        observers = [(Notification.Name.skinAppearanceDidChange, look as AnyObject), (.preferencesDidChange, preferences)].map { name, sender in
            NotificationCenter.default.addObserver(forName: name, object: sender, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { self.tree.showsHidden = self.preferences.showsHiddenFiles }
                    self?.chooseSizes()
                    self?.content.appearanceChanged()
                    self?.container.needsLayout = true
                    self?.container.needsDisplay = true
                    self?.showTravel()
                    self?.showTitleIcon()
                }
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .openFoldersDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.content.openFoldersChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .filesDidChange, object: commands, queue: nil) { [weak self] notification in
            let change = FileCommands.Change(notification)
            MainActor.assumeIsolated {
                guard let self, let change else { return }
                for item in change.relocations {
                    guard let new = item.new else { continue }
                    self.tree.relocate(item.old, to: new)
                    self.desk.relocate(item.old, to: new)
                }
                // Usually the new names have not been read yet, and reading them moves the icons.
                let new = Set(change.relocations.compactMap { $0.new.map(IconDesk.path) })
                if !new.isEmpty, self.model.items.contains(where: { new.contains(IconDesk.path($0.url)) }) { self.icons?.placesChanged() }
                // Other disks' parts of the Trash are not watched.
                if self.isTrash { self.tree.reload() } else { self.tree.refresh(change.folders) }
                self.showSpace()
            }
        })
        if FolderPath.isComputer(folder) || isTrash {
            // A disk's folder can appear a moment before the disk does.
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                diskObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tree.reload() }
                })
            }
        }
        OpenFolders.shared.add(folder)
        if existing == nil {
            if let place = state.popUp { window.becomePopUp(place) } else if state.isShaded { window.setShaded(true) }
        }
        showTravel()
        modelChanged()
        tree.start()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Back and Forward

    private func showTravel() {
        // A pop-up window keeps its folder.
        guard !isPopUp else { return container.travel = nil }
        container.travel = preferences.reusesWindow || history.back != nil || history.forward != nil ? (history.back != nil, history.forward != nil) : nil
    }

    @objc func goBack(_ sender: Any?) { if history.back != nil, !isPopUp { onGoBack?() } else { NSSound.beep() } }
    @objc func goForward(_ sender: Any?) { if history.forward != nil, !isPopUp { onGoForward?() } else { NSSound.beep() } }

    /// Lets go of the window, so that another folder can take it over.
    func leaveWindow() -> ClassicWindow? {
        guard let window = classicWindow else { return nil }
        finish()
        window.delegate = nil
        self.window = nil
        return window
    }

    /// Ends everything that depends on the folder being shown.
    private func finish() {
        content.renamer.end(commit: true)
        tree.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        diskObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        diskObservers = []
        OpenFolders.shared.remove(folder)
    }

    // MARK: Contents

    private static func makeContent(_ mode: ViewMode, look: SkinAppearance, preferences: Preferences, sort: FolderSort, widths: [String: Double]?, desk: IconDesk) -> any FolderContent {
        mode != .list ? IconViewController(look: look, preferences: preferences, isSmall: mode == .smallIcons, desk: desk) : ListViewController(look: look, preferences: preferences, sort: sort, columnWidths: widths)
    }

    private func install(_ content: any FolderContent) {
        content.onOpen = { [weak self] in self?.onOpen?($0) }
        content.onSelectionChange = { [weak self] in self?.selectionChanged() }
        content.drop = drop
        content.onTrash = { [weak self] urls in
            guard let self, !urls.contains(where: commands.trash.contains) else { return }
            discard(urls)
        }
        content.contextMenu = { [weak self] in self?.contextMenu(onItems: $0) ?? NSMenu() }
        content.renamer.onRename = { [weak self] in self?.rename($0, to: $1) }
        // The selection may have changed since the click.
        content.renamer.onNameClick = { [weak self] in if let self, changeable == [$0] { content.beginRenaming($0, typed: nil) } }
        if let list = content as? ListViewController {
            list.onSort = { [weak self] in self?.setSort($0) }
            list.onColumnsChange = { [weak self, weak list] in
                self?.columnWidths = list?.columnWidths
                self?.stateChanged()
            }
        }
        container.contentView = content.view
        (content as? IconViewController)?.onPlacesChange = { [weak self] in self?.stateChanged() }
        showGrid()
        container.contentCoversLine = content is ListViewController
        window?.initialFirstResponder = content.focusView
        window?.makeFirstResponder(content.focusView)
    }

    private func modelChanged() {
        let selection = content.selectedURLs
        if isDisconnected { content.renamer.end(commit: false) }
        desk.forgetRenamed(showing: model.items)
        content.show(tree)
        showAwaited(selectionBefore: selection)
        selectionChanged()
        if tree.expandedFolders != savedExpansion { stateChanged() }
        showTitleIcon()
        container.space = model.space
        switch model.phase {
        case .loading where model.items.isEmpty: container.status = .loading
        case .failed(let message, let isPermission): container.status = .failed(message, isPermission: isPermission)
        case .disconnected(let message, let isTrying): container.status = .disconnected(message, isTrying: isTrying)
        default: container.status = .items(tree.visibleNodes.count { $0.item != nil })
        }
        // Hiding the contents takes the keyboard from them.
        if let window, !content.view.isHidden, window.firstResponder === window { window.makeFirstResponder(content.focusView) }
    }

    private func showTitleIcon() {
        let icon = titleIcon(of: folder)
        if let window = classicWindow, window.titleIcon !== icon { window.titleIcon = icon }
    }

    private func selectionChanged() {
        updatePreview()
        showSpace()
    }

    /// Says how full the selected disk is, if there is one.
    private func showSpace() {
        let items = tree.items(at: content.selectedURLs), disk = items.count == 1 && items[0].isVolume ? items[0] : nil
        if disk?.url != measured { container.diskNote = nil }
        measured = disk?.url
        guard let disk else { return }
        Task { [weak self] in
            let free = await DirectoryLoader.space(at: disk.url)?.available
            // Something else may have been selected meanwhile.
            if let self, measured == disk.url { container.diskNote = free.map(disk.spaceNote) }
        }
    }

    private func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode else { return }
        content.renamer.end(commit: true)
        let selection = content.selectedURLs
        viewMode = mode
        tree.showsExpanded = mode == .list
        content = Self.makeContent(mode, look: look, preferences: preferences, sort: model.sortOrder, widths: columnWidths, desk: desk)
        install(content)
        chooseSizes()
        content.show(tree)
        content.selectedURLs = selection
        selectionChanged()
        stateChanged()
    }

    /// Adding up folders is slow, so it is only done where the sizes can be seen.
    private func chooseSizes() {
        tree.sizesFolders = preferences.calculatesFolderSizes && viewMode == .list && preferences.columns.contains(.size)
    }

    private func setSort(_ sort: FolderSort) {
        guard sort != model.sortOrder else { return }
        tree.sortOrder = sort
        (content as? ListViewController)?.setSort(sort)
        stateChanged()
    }

    // MARK: Places of icons

    private var icons: IconViewController? { content as? IconViewController }
    /// The mark in the strip says that icons keep to a grid.
    private func showGrid() { container.showsGrid = icons != nil && desk.places.arrangement != .free }
    private var canArrange: Bool { icons != nil && !isOutOfSight }
    private var canCleanUp: Bool { canArrange && desk.places.arrangement == .free && model.phase == .loaded }

    @objc func arrangeIcons(_ sender: NSMenuItem) {
        guard canArrange, let new = (sender.representedObject as? String).flatMap(IconArrangement.init) else { return NSSound.beep() }
        desk.places.arrangement = new
        icons?.placesChanged()
        showGrid()
        stateChanged()
    }

    @objc func cleanUp(_ sender: Any?) {
        guard canCleanUp else { return NSSound.beep() }
        icons?.cleanUp()
        stateChanged()
    }

    /// The places to remember, without those of items that have gone.
    private var placesToSave: [String: CGPoint]? {
        var places = desk.places.places
        if model.phase == .loaded {
            let names = Set(model.items.map { desk.name(of: $0.url) })
            // Hidden files may only be out of sight.
            places = places.filter { names.contains($0.key) || $0.key.hasPrefix(".") }
        }
        return places.isEmpty ? nil : places
    }

    private func stateChanged() {
        savedExpansion = tree.expandedFolders
        if let state { onStateChange?(state) }
    }

    /// How the window looks now, to be remembered.
    var state: FolderViewState? {
        guard let window = classicWindow else { return nil }
        let expanded = tree.expandedFolders
        var frame = window.ordinaryPlace
        if let visit, visit.window == frame { frame = visit.own }
        return FolderViewState(frame: frame, viewMode: viewMode, sort: model.sortOrder, isShaded: window.isShaded && window.popUp == nil,
                               columnWidths: columnWidths, expandedFolders: expanded.isEmpty ? nil : expanded,
                               arrangement: desk.places.arrangement == .sorted ? nil : desk.places.arrangement, iconPlaces: placesToSave, popUp: window.popUp)
    }

    func iconFrame(for url: URL) -> CGRect? { classicWindow?.isShaded == true ? nil : content.iconFrame(for: url) }

    /// This folder, then each one that contains it, ending with the disk and the computer.
    func pathMenu() -> NSMenu {
        let menu = NSMenu(), font = look.font(.system).font
        for url in FolderPath.hierarchy(of: folder) {
            let item = NSMenuItem(title: title(of: url), action: #selector(openFromPath(_:)), keyEquivalent: "")
            item.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: font])
            item.image = titleIcon(of: url)
            item.representedObject = url
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    private var isTrash: Bool { commands.trash.isTrash(folder) }
    private var isInTrash: Bool { commands.trash.contains(folder) }
    private func title(of url: URL) -> String { commands.trash.isTrash(url) ? "Trash" : url.displayName }
    /// The small icon for a title bar or path menu.
    private func titleIcon(of url: URL) -> NSImage { IconStore.shared.drawn(titleIconKind(of: url), size: 16, skin: look.skin) }
    /// Judged from what this window already knows, so it never waits for a disk.
    func titleIconKind(of url: URL) -> IconStore.Kind {
        // Finder's own notes are not something anyone deleted. Seen from a folder
        // inside it, the Trash cannot be empty.
        if commands.trash.isTrash(url) { return .trash(isFull: !isTrash || model.items.contains { $0.url.lastPathComponent != ".DS_Store" }) }
        if FolderPath.isComputer(url) { return .computer }
        return isOnServer(url) ? .server : FolderPath.isDisk(url) ? .disk : .folder
    }

    // MARK: Selecting new items

    /// Items to select once they have been read from disk.
    private struct Awaited {
        let paths: Set<String>
        let thenRename: Bool
        /// Choosing something else meanwhile cancels it.
        var selection: Set<URL>
        let since = ContinuousClock.now
    }

    func select(_ urls: [URL], thenRename: Bool = false) {
        guard !urls.isEmpty else { return }
        awaited = Awaited(paths: Set(urls.map(\.standardizedFileURL.path)), thenRename: thenRename, selection: content.selectedURLs)
        showAwaited(selectionBefore: content.selectedURLs)
    }

    private func showAwaited(selectionBefore: Set<URL>) {
        guard let awaited else { return }
        guard awaited.selection == selectionBefore, content.renamer.url == nil, ContinuousClock.now - awaited.since < .seconds(15) else {
            self.awaited = nil
            return
        }
        let items = tree.items(atPaths: awaited.paths)
        guard items.count == awaited.paths.count else {
            self.awaited?.selection = content.selectedURLs
            return
        }
        self.awaited = nil
        content.selectedURLs = Set(items.map(\.url))
        content.scrollToSelection()
        if awaited.thenRename, let item = items.first, classicWindow?.isShaded == false { content.beginRenaming(item.url, typed: nil) }
    }

    // MARK: Changing files

    private var isShaded: Bool { classicWindow?.isShaded ?? false }
    var isPopUp: Bool { classicWindow?.popUp != nil }
    /// Does nothing to an ordinary window.
    func closeToTab() { if isPopUp { classicWindow?.setShaded(true) } }
    private var isDisconnected: Bool { if case .disconnected = model.phase { true } else { false } }
    /// Nothing may happen to items that cannot be seen.
    private var isOutOfSight: Bool { isShaded || isDisconnected }
    func isOnServer(_ disk: URL) -> Bool { model.serverPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path == disk.standardizedFileURL.path } ?? false }
    /// Lets Try Again connect to a server that is gone.
    func connect(with connector: ServerConnector) { model.reconnect = connector.connect }

    /// The selected items, or none if they cannot be changed just now.
    private var changeable: [URL] {
        let items = tree.items(at: content.selectedURLs)
        return isOutOfSight || content.renamer.url != nil || items.contains { $0.isVolume || commands.trash.contains($0.url) } ? [] : items.map(\.url)
    }

    private var isReady: Bool { !FolderPath.isComputer(folder) && model.phase == .loaded }
    private var canReceive: Bool { !isShaded && isReady }
    private var canMakeFolder: Bool { canReceive && !isInTrash && content.renamer.url == nil }
    private var canCopy: Bool { !isOutOfSight && content.renamer.url == nil && !content.selectedURLs.isEmpty }
    private var canPaste: Bool { canMakeFolder && commands.pasteboard.hasFiles }

    /// Runs an operation and selects what it made, unless something else has
    /// been selected meanwhile.
    /// `point` is where they were dropped in the icon view, if they were.
    private func run(_ operation: FileOperation, thenRename: Bool = false, at point: CGPoint? = nil) {
        let before = content.selectedURLs
        Task {
            let created = await commands.run(operation).created
            if let point { icons?.put(created, at: point) }
            if content.selectedURLs.isSubset(of: before) { select(created, thenRename: thenRename) }
        }
    }

    private func receive(_ urls: [URL], _ action: DropRule.Action, into folder: URL) {
        if commands.trash.contains(folder) { return discard(urls) }
        run(action == .copy ? .copy(urls, into: folder) : .move(urls, into: folder), at: dropPoint(in: folder))
    }

    /// Where something is being dropped, if that is in the open and not on a folder.
    private func dropPoint(in folder: URL) -> CGPoint? { folder.standardizedFileURL.path == self.folder.standardizedFileURL.path ? icons?.dropPoint : nil }

    /// Things go to the Trash. Disks are ejected, as on a classic Mac.
    private func discard(_ urls: [URL]) {
        let disks = urls.filter { FolderPath.isDisk($0) && $0.standardizedFileURL.path != "/" }, others = urls.filter { !disks.contains($0) }
        if !others.isEmpty { run(.trash(others)) }
        if !disks.isEmpty { Task { await commands.eject(disks) } }
    }

    /// Copies promised files from where they arrive, so that names in use are
    /// asked about, and undoing puts them in the Trash.
    func receive(_ promises: [NSFilePromiseReceiver], into folder: URL) {
        let before = content.selectedURLs, point = dropPoint(in: folder)
        Task {
            guard let arrived = try? await PromisedFiles.collect(promises) else { return commands.tell(Self.notReceived, "") }
            if arrived.failed { commands.tell(Self.notReceived, "The app they came from did not supply them.") }
            if !arrived.files.isEmpty {
                let created = await commands.run(.copy(arrived.files, into: folder)).created
                if let point { icons?.put(created, at: point) }
                if content.selectedURLs.isSubset(of: before) { select(created) }
            }
            try? FileManager.default.removeItem(at: arrived.folder)
        }
    }
    private static let notReceived = "Some of the items could not be received."

    @objc func copy(_ sender: Any?) {
        if canCopy { commands.pasteboard.writeFiles(tree.items(at: content.selectedURLs).map(\.url)) } else { NSSound.beep() }
    }
    /// As text, one to a line. With nothing selected, it is this folder's own.
    @objc func copyPathname(_ sender: Any?) {
        // Leaves out the "/private" that macOS puts before "/tmp".
        let paths = infoURLs.map(\.standardizedFileURL.path)
        guard !paths.isEmpty else { return NSSound.beep() }
        commands.pasteboard.clearContents()
        commands.pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }
    private var copyPathnameTitle: String {
        let items = usableItems
        if items.count > 1 { return "Copy \(items.count) Items as Pathnames" }
        guard !infoURLs.isEmpty else { return "Copy as Pathname" }
        return "Copy “\(items.first.map(preferences.name) ?? title(of: folder))” as Pathname"
    }
    @objc func paste(_ sender: Any?) { pasteFiles(.copy) }
    @objc func moveHere(_ sender: Any?) { pasteFiles(.move) }
    private func pasteFiles(_ action: DropRule.Action) {
        if canPaste { receive(commands.pasteboard.fileURLs, action, into: folder) } else { NSSound.beep() }
    }

    @objc func newFolder(_ sender: Any?) { if canMakeFolder { run(.newFolder(in: folder), thenRename: true) } else { NSSound.beep() } }
    @objc func duplicateSelection(_ sender: Any?) { change { .duplicate($0) } }
    @objc func makeAlias(_ sender: Any?) { change { .makeAlias($0) } }
    @objc func moveToTrash(_ sender: Any?) { change { .trash($0) } }
    @objc func emptyTrash(_ sender: Any?) { Task { await commands.emptyTrash() } }
    private func change(_ operation: ([URL]) -> FileOperation) {
        let urls = changeable
        if urls.isEmpty { NSSound.beep() } else { run(operation(urls)) }
    }

    @objc func renameSelection(_ sender: Any?) {
        let urls = changeable
        if urls.count == 1 { content.beginRenaming(urls[0], typed: nil) } else { NSSound.beep() }
    }

    private func rename(_ url: URL, to name: String) {
        Task {
            let result = await commands.run(.rename(url, to: name))
            select(result.created)
            switch result.failures.first?.error {
            // Lets a name that cannot be used be corrected, unless something else has begun.
            case .badName, .nameTaken: if content.renamer.url == nil, !isShaded, window?.isVisible == true { content.beginRenaming(url, typed: name) }
            default: break
            }
        }
    }

    func contextMenu(onItems: Bool) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, to menu: NSMenu, _ object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = object
            menu.addItem(item)
        }
        func addMenu(_ title: String, _ submenu: NSMenu) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = submenu
            menu.addItem(holder)
        }
        if onItems {
            add("Open", #selector(openSelection(_:)), to: menu)
            let items = tree.items(at: content.selectedURLs)
            if items.contains(where: \.isVolume) {
                if !ejectable.isEmpty { add("Eject", #selector(eject(_:)), to: menu) }
                add("Get Info", #selector(getInfo(_:)), to: menu)
                return menu
            }
            addMenu("Open With", OpenWithMenu { [weak self] in self })
            add("Get Info", #selector(getInfo(_:)), to: menu)
            add("Quick Look", #selector(quickLook(_:)), to: menu)
            menu.addItem(.separator())
            add("Copy", #selector(copy(_:)), to: menu)
            menu.items.last?.keyEquivalentModifierMask = []
            // Takes the place of Copy while Option is held.
            add(copyPathnameTitle, #selector(copyPathname(_:)), to: menu)
            menu.items.last?.keyEquivalentModifierMask = .option
            menu.items.last?.isAlternate = true
            if items.contains(where: { commands.trash.contains($0.url) }) { return menu }
            if items.count == 1 { add("Rename", #selector(renameSelection(_:)), to: menu) }
            add("Duplicate", #selector(duplicateSelection(_:)), to: menu)
            add("Make Alias", #selector(makeAlias(_:)), to: menu)
            addMenu("Label", Labels.menu(target: self))
            menu.addItem(.separator())
            add("Move to Trash", #selector(moveToTrash(_:)), to: menu)
        } else {
            if isTrash {
                add("Empty Trash…", #selector(emptyTrash(_:)), to: menu)
            } else if !isInTrash {
                add("New Folder", #selector(newFolder(_:)), to: menu)
                add("Paste", #selector(paste(_:)), to: menu)
            }
            let view = NSMenu()
            add("as Icons", #selector(viewAsIcons(_:)), to: view)
            add("as Small Icons", #selector(viewAsSmallIcons(_:)), to: view)
            add("as List", #selector(viewAsList(_:)), to: view)
            view.addItem(.separator())
            add("as Window", #selector(viewAsWindow(_:)), to: view)
            add("as Pop-up Window", #selector(viewAsPopUpWindow(_:)), to: view)
            view.addItem(.separator())
            for key in [SortKey.name, .modified, .size, .kind] { add("Sort by \(key.title)", #selector(sortBy(_:)), to: view, key.rawValue) }
            view.addItem(.separator())
            let arrange = NSMenuItem(title: "Arrange Icons", action: nil, keyEquivalent: "")
            arrange.submenu = NSMenu()
            for arrangement in IconArrangement.allCases { add(arrangement.title, #selector(arrangeIcons(_:)), to: arrange.submenu!, arrangement.rawValue) }
            view.addItem(arrange)
            add("Clean Up", #selector(cleanUp(_:)), to: view)
            addMenu("View", view)
            add("Get Info", #selector(getInfo(_:)), to: menu)
        }
        return menu
    }

    // MARK: Looking at items

    /// The selected items, or none if commands are off just now.
    var usableItems: [FileItem] { isOutOfSight || content.renamer.url != nil ? [] : tree.items(at: content.selectedURLs) }

    @objc func openWithApp(_ sender: NSMenuItem) { if let app = sender.representedObject as? URL { openUsable(with: app) } }
    @objc func openWithOther(_ sender: Any?) { openUsable(with: nil) }
    private func openUsable(with app: URL?) {
        let items = usableItems
        if items.isEmpty { NSSound.beep() } else { onOpenWith?(items, app) }
    }

    /// The selected items, or else this folder.
    private var infoURLs: [URL] {
        if isOutOfSight || content.renamer.url != nil { return [] }
        let items = usableItems
        return !items.isEmpty ? items.map(\.url) : FolderPath.isComputer(folder) ? [] : [folder]
    }
    @objc func getInfo(_ sender: Any?) {
        let urls = infoURLs
        if urls.isEmpty { NSSound.beep() } else { onInfo?(urls) }
    }

    /// The selected disks, or else the one this window shows.
    private var ejectable: [URL] {
        if isShaded || content.renamer.url != nil { return [] }
        let items = usableItems
        if items.isEmpty { return FolderPath.isDisk(folder) && folder.standardizedFileURL.path != "/" ? [folder] : [] }
        return items.allSatisfy(\.isEjectable) ? items.map(\.url) : []
    }
    @objc func eject(_ sender: Any?) {
        let disks = ejectable
        if disks.isEmpty { NSSound.beep() } else { Task { await commands.eject(disks) } }
    }

    @objc func setLabel(_ sender: NSMenuItem) {
        guard let tag = Labels.tag(sender.tag) else { return change { .label($0, .clear) } }
        let isOnAll = labelState(sender.tag) == .on
        change { .label($0, isOnAll ? .remove(name: tag.name) : .add(tag)) }
    }

    private func labelState(_ number: Int) -> NSControl.StateValue {
        let items = usableItems
        guard !items.isEmpty else { return .off }
        guard let tag = Labels.tag(number) else { return items.allSatisfy { $0.labelColor == 0 } ? .on : .off }
        let count = items.count { $0.tags.contains(tag.name) }
        return count == 0 ? .off : count == items.count ? .on : .mixed
    }

    // MARK: Quick Look

    /// Replaced in tests, which should not show Apple's panel.
    var togglePreview: () -> Void = {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
    }
    /// The panel while it is showing this window's items.
    private weak var preview: QLPreviewPanel?
    private(set) var previewed: [FileItem] = []

    @objc func quickLook(_ sender: Any?) { if canQuickLook { togglePreview() } else { NSSound.beep() } }
    private var canQuickLook: Bool { !usableItems.isEmpty || preview != nil }

    private func updatePreview() {
        guard let preview else { return }
        let new = usableItems
        guard new != previewed else { return }
        previewed = new
        preview.reloadData()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            previewed = usableItems
            preview = panel
            panel.dataSource = self
            panel.delegate = self
        }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            preview = nil
            previewed = []
        }
    }

    // MARK: Menu commands

    @objc func openSelection(_ sender: Any?) {
        if !isDisconnected { onOpen?(tree.items(at: content.selectedURLs)) }
    }
    @objc func openEnclosingFolder(_ sender: Any?) { if let url = FolderPath.enclosing(folder) { onOpenFolder?(url) } }
    @objc private func openFromPath(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { onOpenFolder?(url) } }
    @objc func viewAsIcons(_ sender: Any?) { setViewMode(.icons) }
    @objc func viewAsSmallIcons(_ sender: Any?) { setViewMode(.smallIcons) }
    @objc func viewAsList(_ sender: Any?) { setViewMode(.list) }
    @objc func viewAsWindow(_ sender: Any?) { classicWindow?.becomeOrdinary() }
    @objc func viewAsPopUpWindow(_ sender: Any?) { classicWindow?.becomePopUp() }
    @objc func refresh(_ sender: Any?) { tree.retry() }
    @objc func sortBy(_ sender: NSMenuItem) {
        guard let key = (sender.representedObject as? String).flatMap(SortKey.init) else { return }
        setSort(FolderSort(key: key))
        // Icons that are not kept arranged are put in order once.
        if canArrange, desk.places.arrangement != .sorted {
            icons?.arrange(by: model.sortOrder)
            stateChanged()
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openSelection(_:)): return !isDisconnected && !content.selectedURLs.isEmpty
        case #selector(newFolder(_:)): return canMakeFolder
        case #selector(emptyTrash(_:)): return commands.canEmptyTrash
        case #selector(copy(_:)): return canCopy
        case #selector(copyPathname(_:)):
            item.title = copyPathnameTitle
            return !infoURLs.isEmpty
        case #selector(paste(_:)), #selector(moveHere(_:)): return canPaste
        case #selector(getInfo(_:)): return !infoURLs.isEmpty
        case #selector(quickLook(_:)): return canQuickLook
        case #selector(eject(_:)): return !ejectable.isEmpty
        case #selector(setLabel(_:)):
            item.state = labelState(item.tag)
            return !changeable.isEmpty
        case #selector(renameSelection(_:)): return changeable.count == 1
        case #selector(duplicateSelection(_:)), #selector(makeAlias(_:)), #selector(moveToTrash(_:)): return !changeable.isEmpty
        case #selector(goBack(_:)): return history.back != nil && !isPopUp
        case #selector(goForward(_:)): return history.forward != nil && !isPopUp
        case #selector(openEnclosingFolder(_:)): return FolderPath.enclosing(folder) != nil
        case #selector(viewAsIcons(_:)): item.state = viewMode == .icons ? .on : .off
        case #selector(viewAsWindow(_:)): item.state = isPopUp ? .off : .on
        case #selector(viewAsPopUpWindow(_:)): item.state = isPopUp ? .on : .off
        case #selector(viewAsSmallIcons(_:)): item.state = viewMode == .smallIcons ? .on : .off
        case #selector(arrangeIcons(_:)):
            item.state = icons != nil && item.representedObject as? String == desk.places.arrangement.rawValue ? .on : .off
            return canArrange
        case #selector(cleanUp(_:)): return canCleanUp
        case #selector(viewAsList(_:)): item.state = viewMode == .list ? .on : .off
        case #selector(sortBy(_:)): item.state = (icons == nil || desk.places.arrangement == .sorted) && item.representedObject as? String == model.sortOrder.key.rawValue ? .on : .off
        default: break
        }
        return true
    }

    // MARK: Window

    func windowDidMove(_ notification: Notification) { stateChanged() }
    func windowDidResize(_ notification: Notification) { stateChanged() }
    func windowDidResignKey(_ notification: Notification) { content.renamer.cancelClick() }
    func windowDidBecomeKey(_ notification: Notification) { 
        if isTrash { tree.reload() } else { tree.refreshIfRemote() }
        showSpace()
    }
    func windowWillClose(_ notification: Notification) {
        finish()
        onClose?()
    }
}

extension FolderWindowController: NSMenuItemValidation {}

extension IconArrangement {
    var title: String {
        switch self {
        case .sorted: "Keep Arranged"
        case .grid: "Snap to Grid"
        case .free: "Place Anywhere"
        }
    }
}

extension FolderWindowController: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewed.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewed.indices.contains(index) ? previewed[index].url as NSURL : nil
    }

    /// Arrow keys choose other items while the panel has the keyboard.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown, let key = event.specialKey, [.upArrow, .downArrow, .leftArrow, .rightArrow].contains(key) else { return false }
        content.focusView.keyDown(with: event)
        return true
    }

    /// The panel grows from the item's icon and shrinks back to it.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        item?.previewItemURL.flatMap { iconFrame(for: $0) } ?? .zero
    }
}

extension FolderWindowController: WindowUndoHandler {
    var undoTitle: String? { commands.undoTitle }
    var redoTitle: String? { commands.redoTitle }
    var canUndo: Bool { commands.canUndo }
    var canRedo: Bool { commands.canRedo }
    func undoFiles() { Task { if let result = await commands.undo() { select(result.created) } } }
    func redoFiles() { Task { if let result = await commands.redo() { select(result.created) } } }
}

extension URL {
    /// A folder's name without asking the disk, which could be a slow server.
    var nameWithoutDisk: String { lastPathComponent.replacingOccurrences(of: ":", with: "/") }
    /// The same, except that the startup disk and the computer go by their own names.
    var displayName: String {
        if FolderPath.isComputer(self) { return SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Computer" }
        return path == "/" ? FileManager.default.displayName(atPath: "/") : nameWithoutDisk
    }
}

extension FileItem {
    /// How full a disk is.
    func spaceNote(free: Int64) -> String {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        return "\(name): \(size(free)) \(capacity.map { "of \(size($0)) " } ?? "")available"
    }
}

/// The strip saying how many items there are, and the view below it.
final class FolderContainerView: NSView, ActivityDependent {
    enum Status: Equatable {
        case loading, items(Int)
        case failed(String, isPermission: Bool)
        case disconnected(String, isTrying: Bool)
    }

    var onRetry: (() -> Void)?
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    /// Which ways the buttons can go, or nil to have no buttons.
    var travel: (back: Bool, forward: Bool)? {
        didSet {
            for button in [backButton, forwardButton] { button.isHidden = travel == nil }
            backButton.isEnabled = travel?.back ?? false
            forwardButton.isEnabled = travel?.forward ?? false
            needsDisplay = true
        }
    }
    var status: Status = .loading { didSet { if status != oldValue { statusChanged() } } }
    var space: DiskSpace? { didSet { if space != oldValue { needsDisplay = true } } }
    /// Says how full the selected disk is, in place of the number of items.
    var diskNote: String? { didSet { if diskNote != oldValue { needsDisplay = true } } }
    var showsGrid = false { didSet { needsDisplay = true } }
    /// A list's headings draw their own top line over the strip's bottom line.
    var contentCoversLine = false { didSet { needsLayout = true } }
    var contentView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let contentView { addSubview(contentView, positioned: .below, relativeTo: message) }
            statusChanged()
            needsLayout = true
        }
    }

    /// True while a drag would put things in this folder.
    var isDropTarget = false { didSet { outline.isHidden = !isDropTarget } }

    private let look: SkinAppearance
    private let outline: DropOutlineView
    private let message = NSStackView()
    private let backButton: TravelButtonView, forwardButton: TravelButtonView
    private let messageText = NSTextField(wrappingLabelWithString: "")
    let retryButton = NSButton(title: "Try Again", target: nil, action: nil)
    private let settingsButton = NSButton(title: "Open Privacy Settings…", target: nil, action: nil)

    init(look: SkinAppearance) {
        self.look = look
        outline = DropOutlineView(look: look)
        backButton = TravelButtonView(isForward: false, look: look)
        forwardButton = TravelButtonView(isForward: true, look: look)
        super.init(frame: .zero)
        retryButton.target = self
        retryButton.action = #selector(retry)
        settingsButton.target = self
        settingsButton.action = #selector(openPrivacySettings)
        messageText.alignment = .center
        message.orientation = .vertical
        message.spacing = 12
        for view in [messageText, retryButton, settingsButton] { message.addArrangedSubview(view) }
        message.isHidden = true
        addSubview(message)
        outline.isHidden = true
        addSubview(outline)
        backButton.onPress = { [weak self] in self?.onBack?() }
        forwardButton.onPress = { [weak self] in self?.onForward?() }
        for button in [backButton, forwardButton] {
            button.isHidden = true
            addSubview(button)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var infoBar: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: look.skin.metrics.infoBarHeight) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let area = CGRect(x: 0, y: infoBar.maxY, width: bounds.width, height: max(0, bounds.height - infoBar.maxY))
        let overlap: CGFloat = contentCoversLine ? 1 : 0
        contentView?.frame = CGRect(x: 0, y: area.minY - overlap, width: area.width, height: area.height + overlap)
        outline.frame = area
        let button = CGSize(width: 16, height: max(0, infoBar.height - 5))
        forwardButton.frame = CGRect(origin: CGPoint(x: infoBar.maxX - button.width - 3, y: 2), size: button)
        backButton.frame = forwardButton.frame.offsetBy(dx: -button.width, dy: 0)
        let width = max(0, min(360, area.width - 40))
        messageText.preferredMaxLayoutWidth = width
        let height = message.fittingSize.height
        message.frame = CGRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.palette.content.setFill()
        bounds.fill()
        let active = isInActiveWindow
        let isPopUp = (window as? ClassicWindow)?.popUp != nil
        look.skin.drawInfoBar(in: infoBar, active: active, showsGrid: showsGrid, isPopUp: isPopUp)
        // Clear of the grips.
        look.skin.drawStripText(stripText, in: infoBar.insetBy(dx: isPopUp ? 16 : 0, dy: 0), buttons: travel == nil ? 0 : 38, font: look.font(.views), active: active)
    }

    var stripText: StripText {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let text = switch status {
        case .loading: "Loading…"
        case .items(let count): count == 1 ? "1 item" : "\(count.formatted()) items"
        case .failed: "Not available"
        case .disconnected: "Disconnected"
        }
        guard case .items = status else { return StripText(status: text) }
        return StripText(status: text, used: space?.used.map { "\(size($0)) in disk" }, available: space.map { "\(size($0.available)) available" }, note: diskNote)
    }

    private func statusChanged() {
        let problem: (text: String, isPermission: Bool, isTrying: Bool)? = switch status {
        case .failed(let text, let isPermission): (text, isPermission, false)
        case .disconnected(let text, let isTrying): (text, false, isTrying)
        case .loading, .items: nil
        }
        if let (text, isPermission, isTrying) = problem {
            retryButton.title = isTrying ? "Trying…" : "Try Again"
            retryButton.isEnabled = !isTrying
            messageText.stringValue = isPermission
                ? text + "\n\nTo open protected folders, turn on Full Disk Access for Finderp in System Settings." : text
            settingsButton.isHidden = !isPermission
            message.isHidden = false
            contentView?.isHidden = true
        } else {
            message.isHidden = true
            contentView?.isHidden = false
        }
        needsLayout = true
        needsDisplay = true
    }

    @objc private func retry() { onRetry?() }
    @objc private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }
}

/// The Back or Forward button in the strip.
final class TravelButtonView: NSView, ActivityDependent {
    var onPress: (() -> Void)?
    var isEnabled = false {
        didSet {
            setAccessibilityEnabled(isEnabled)
            needsDisplay = true
        }
    }
    private let isForward: Bool
    private let look: SkinAppearance
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }

    init(isForward: Bool, look: SkinAppearance) {
        self.isForward = isForward
        self.look = look
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(isForward ? "Forward" : "Back")
        toolTip = isForward ? "Forward" : "Back"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawTravelButton(in: bounds, forward: isForward, enabled: isEnabled && isInActiveWindow, pressed: isPressed)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let isInside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                isPressed = false
                if isInside { onPress?() }
                return
            }
            isPressed = isInside
        }
    }

    override func accessibilityPerformPress() -> Bool {
        if isEnabled { onPress?() }
        return isEnabled
    }
}

/// A border inside a window that a drag would drop things in.
private final class DropOutlineView: NSView {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
        // Stays above rows and icons, which have layers of their own.
        wantsLayer = true
        layer?.zPosition = 2000
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        look.skin.palette.selection.setFill()
        bounds.frame(withWidth: 2)
    }
}
