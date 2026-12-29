import AppKit
import FinderpCore
import FinderpSkin
import SystemConfiguration

/// One open folder.
final class FolderWindowController: NSWindowController, NSWindowDelegate {
    let folder: URL
    var onOpen: (([FileItem]) -> Void)?
    var onOpenFolder: ((URL) -> Void)?
    var onClose: (() -> Void)?
    var onStateChange: ((FolderViewState) -> Void)?

    private let look: SkinAppearance
    private let preferences: Preferences
    private let tree: FolderTree
    private var model: FolderModel { tree.root }
    private let container: FolderContainerView
    private var content: any FolderContent
    private var viewMode: ViewMode
    private var columnWidths: [String: Double]?
    private var savedExpansion: [String]
    private var observers: [any NSObjectProtocol] = []
    private var diskObservers: [any NSObjectProtocol] = []

    private var classicWindow: ClassicWindow? { window as? ClassicWindow }

    init(folder: URL, state: FolderViewState, look: SkinAppearance, preferences: Preferences) {
        self.folder = folder
        self.look = look
        self.preferences = preferences
        viewMode = state.viewMode
        columnWidths = state.columnWidths
        savedExpansion = state.expandedFolders ?? []
        tree = FolderTree(root: FolderModel(url: folder, sortOrder: state.sort), expanded: savedExpansion)
        tree.showsExpanded = state.viewMode == .list
        content = Self.makeContent(state.viewMode, look: look, preferences: preferences, sort: state.sort, widths: state.columnWidths)
        container = FolderContainerView(look: look)
        let window = ClassicWindow(frame: state.frame, content: container, appearance: look)
        super.init(window: window)
        window.title = folder.displayName
        window.titleIcon = IconStore.shared.titleIcon(for: folder, skin: look.skin)
        window.titleMenu = { [weak self] in self?.pathMenu() ?? NSMenu() }
        window.delegate = self
        window.idealContentSize = { [weak self] in
            guard let self else { return .zero }
            let size = content.idealSize
            return CGSize(width: size.width, height: size.height + look.skin.metrics.infoBarHeight)
        }
        window.onShadeChange = { [weak self] in self?.stateChanged() }
        container.onRetry = { [weak self] in self?.tree.reload() }
        install(content)
        tree.onChange = { [weak self] in self?.modelChanged() }
        tree.onDeepLimit = { NSSound.beep() }
        observers = [(Notification.Name.skinAppearanceDidChange, look as AnyObject), (.preferencesDidChange, preferences)].map { name, sender in
            NotificationCenter.default.addObserver(forName: name, object: sender, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.content.appearanceChanged()
                    self?.container.needsDisplay = true
                }
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .openFoldersDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.content.openFoldersChanged() }
        })
        if FolderPath.isComputer(folder) {
            // A disk's folder can appear a moment before the disk does.
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                diskObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tree.reload() }
                })
            }
        }
        OpenFolders.shared.add(folder)
        if state.isShaded { window.setShaded(true) }
        modelChanged()
        tree.start()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Contents

    private static func makeContent(_ mode: ViewMode, look: SkinAppearance, preferences: Preferences, sort: FolderSort, widths: [String: Double]?) -> any FolderContent {
        mode == .icons ? IconViewController(look: look, preferences: preferences) : ListViewController(look: look, preferences: preferences, sort: sort, columnWidths: widths)
    }

    private func install(_ content: any FolderContent) {
        content.onOpen = { [weak self] in self?.onOpen?($0) }
        if let list = content as? ListViewController {
            list.onSort = { [weak self] in self?.setSort($0) }
            list.onColumnsChange = { [weak self, weak list] in
                self?.columnWidths = list?.columnWidths
                self?.stateChanged()
            }
        }
        container.contentView = content.view
        container.showsGrid = content is IconViewController
        container.contentCoversLine = content is ListViewController
        window?.initialFirstResponder = content.focusView
        window?.makeFirstResponder(content.focusView)
    }

    private func modelChanged() {
        content.show(tree)
        if tree.expandedFolders != savedExpansion { stateChanged() }
        container.availableBytes = model.availableBytes
        switch model.phase {
        case .loading where model.items.isEmpty: container.status = .loading
        case .failed(let message, let isPermission): container.status = .failed(message, isPermission: isPermission)
        default: container.status = .items(tree.visibleNodes.count { $0.item != nil })
        }
    }

    private func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode else { return }
        let selection = content.selectedURLs
        viewMode = mode
        tree.showsExpanded = mode == .list
        content = Self.makeContent(mode, look: look, preferences: preferences, sort: model.sortOrder, widths: columnWidths)
        install(content)
        content.show(tree)
        content.selectedURLs = selection
        stateChanged()
    }

    private func setSort(_ sort: FolderSort) {
        guard sort != model.sortOrder else { return }
        tree.sortOrder = sort
        (content as? ListViewController)?.setSort(sort)
        stateChanged()
    }

    private func stateChanged() {
        guard let window = classicWindow else { return }
        savedExpansion = tree.expandedFolders
        onStateChange?(FolderViewState(frame: window.expandedFrame, viewMode: viewMode, sort: model.sortOrder,
                                       isShaded: window.isShaded, columnWidths: columnWidths,
                                       expandedFolders: savedExpansion.isEmpty ? nil : savedExpansion))
    }

    func iconFrame(for url: URL) -> CGRect? { classicWindow?.isShaded == true ? nil : content.iconFrame(for: url) }

    /// This folder, then each one that contains it, ending with the disk and the computer.
    func pathMenu() -> NSMenu {
        let menu = NSMenu(), font = look.font(.system).font
        for url in FolderPath.hierarchy(of: folder) {
            let item = NSMenuItem(title: url.displayName, action: #selector(openFromPath(_:)), keyEquivalent: "")
            item.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: font])
            item.image = IconStore.shared.titleIcon(for: url, skin: look.skin)
            item.representedObject = url
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    // MARK: Menu commands

    @objc func openSelection(_ sender: Any?) {
        onOpen?(tree.items(at: content.selectedURLs))
    }
    @objc func openEnclosingFolder(_ sender: Any?) { if let url = FolderPath.enclosing(folder) { onOpenFolder?(url) } }
    @objc private func openFromPath(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { onOpenFolder?(url) } }
    @objc func viewAsIcons(_ sender: Any?) { setViewMode(.icons) }
    @objc func viewAsList(_ sender: Any?) { setViewMode(.list) }
    @objc func refresh(_ sender: Any?) { tree.reload() }
    @objc func sortBy(_ sender: NSMenuItem) {
        if let key = (sender.representedObject as? String).flatMap(SortKey.init) { setSort(FolderSort(key: key)) }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openSelection(_:)): return !content.selectedURLs.isEmpty
        case #selector(openEnclosingFolder(_:)): return FolderPath.enclosing(folder) != nil
        case #selector(viewAsIcons(_:)): item.state = viewMode == .icons ? .on : .off
        case #selector(viewAsList(_:)): item.state = viewMode == .list ? .on : .off
        case #selector(sortBy(_:)): item.state = item.representedObject as? String == model.sortOrder.key.rawValue ? .on : .off
        default: break
        }
        return true
    }

    // MARK: Window

    func windowDidMove(_ notification: Notification) { stateChanged() }
    func windowDidResize(_ notification: Notification) { stateChanged() }
    func windowDidBecomeKey(_ notification: Notification) { tree.refreshIfRemote() }
    func windowWillClose(_ notification: Notification) {
        tree.stop()
        diskObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        diskObservers = []
        OpenFolders.shared.remove(folder)
        onClose?()
    }
}

extension FolderWindowController: NSMenuItemValidation {}

extension URL {
    /// A folder's name without asking the disk, which could be a slow server.
    var nameWithoutDisk: String { lastPathComponent.replacingOccurrences(of: ":", with: "/") }
    /// The same, except that the startup disk and the computer go by their own names.
    var displayName: String {
        if FolderPath.isComputer(self) { return SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Computer" }
        return path == "/" ? FileManager.default.displayName(atPath: "/") : nameWithoutDisk
    }
}

/// The strip saying how many items there are, and the view below it.
final class FolderContainerView: NSView, ActivityDependent {
    enum Status: Equatable {
        case loading, items(Int)
        case failed(String, isPermission: Bool)
    }

    var onRetry: (() -> Void)?
    var status: Status = .loading { didSet { if status != oldValue { statusChanged() } } }
    var availableBytes: Int64? { didSet { if availableBytes != oldValue { needsDisplay = true } } }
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

    private let look: SkinAppearance
    private let message = NSStackView()
    private let messageText = NSTextField(wrappingLabelWithString: "")
    private let settingsButton = NSButton(title: "Open Privacy Settings…", target: nil, action: nil)

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
        let retry = NSButton(title: "Try Again", target: self, action: #selector(retry))
        settingsButton.target = self
        settingsButton.action = #selector(openPrivacySettings)
        messageText.alignment = .center
        message.orientation = .vertical
        message.spacing = 12
        for view in [messageText, retry, settingsButton] { message.addArrangedSubview(view) }
        message.isHidden = true
        addSubview(message)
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
        let width = max(0, min(360, area.width - 40))
        messageText.preferredMaxLayoutWidth = width
        let height = message.fittingSize.height
        message.frame = CGRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.palette.content.setFill()
        bounds.fill()
        let active = isInActiveWindow, palette = look.skin.palette, font = look.font(.views)
        look.skin.drawInfoBar(in: infoBar, active: active, showsGrid: showsGrid)
        var text = switch status {
        case .loading: "Loading…"
        case .items(let count): count == 1 ? "1 item" : "\(count.formatted()) items"
        case .failed: "Not available"
        }
        if case .items = status, let availableBytes {
            text += ", \(ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)) available"
        }
        // Equal room on both sides keeps it centred beside the grid mark.
        SkinText.drawLine(SkinText.attributed(text, font: font, color: active ? palette.text : palette.inactiveText, alignment: .center),
                          in: infoBar.insetBy(dx: 20, dy: 0), font: font)
    }

    private func statusChanged() {
        if case .failed(let text, let isPermission) = status {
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
