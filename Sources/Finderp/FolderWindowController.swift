import AppKit
import FinderpCore
import FinderpSkin

/// One open folder.
final class FolderWindowController: NSWindowController, NSWindowDelegate {
    let folder: URL
    var onOpen: (([FileItem]) -> Void)?
    var onOpenParent: (() -> Void)?
    var onClose: (() -> Void)?
    var onStateChange: ((FolderViewState) -> Void)?

    private let look: SkinAppearance
    private let model: FolderModel
    private let container: FolderContainerView
    private var content: any FolderContent
    private var viewMode: ViewMode
    private var columnWidths: [String: Double]?
    private var observer: (any NSObjectProtocol)?

    private var classicWindow: ClassicWindow? { window as? ClassicWindow }

    init(folder: URL, state: FolderViewState, look: SkinAppearance) {
        self.folder = folder
        self.look = look
        viewMode = state.viewMode
        columnWidths = state.columnWidths
        model = FolderModel(url: folder, sortOrder: state.sort)
        content = Self.makeContent(state.viewMode, look: look, sort: state.sort, widths: state.columnWidths)
        container = FolderContainerView(look: look)
        let window = ClassicWindow(frame: state.frame, content: container, appearance: look)
        super.init(window: window)
        window.title = folder.path == "/" ? "Computer" : folder.nameWithoutDisk
        window.delegate = self
        window.idealContentSize = { [weak self] in
            guard let self else { return .zero }
            let size = content.idealSize
            return CGSize(width: size.width, height: size.height + look.skin.metrics.infoBarHeight)
        }
        window.onShadeChange = { [weak self] in self?.stateChanged() }
        container.onRetry = { [weak self] in self?.model.reload() }
        install(content)
        model.onChange = { [weak self] in self?.modelChanged() }
        observer = NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.content.appearanceChanged()
                self?.container.needsDisplay = true
            }
        }
        if state.isShaded { window.setShaded(true) }
        modelChanged()
        model.start()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Contents

    private static func makeContent(_ mode: ViewMode, look: SkinAppearance, sort: FolderSort, widths: [String: Double]?) -> any FolderContent {
        mode == .icons ? IconViewController(look: look) : ListViewController(look: look, sort: sort, columnWidths: widths)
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
        window?.initialFirstResponder = content.focusView
        window?.makeFirstResponder(content.focusView)
    }

    private func modelChanged() {
        content.show(model.items)
        switch model.phase {
        case .loading where model.items.isEmpty: container.status = .loading
        case .failed(let message, let isPermission): container.status = .failed(message, isPermission: isPermission)
        default: container.status = .items(model.items.count)
        }
    }

    private func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode else { return }
        let selection = content.selectedURLs
        viewMode = mode
        content = Self.makeContent(mode, look: look, sort: model.sortOrder, widths: columnWidths)
        install(content)
        content.show(model.items)
        content.selectedURLs = selection
        stateChanged()
    }

    private func setSort(_ sort: FolderSort) {
        guard sort != model.sortOrder else { return }
        model.sortOrder = sort
        (content as? ListViewController)?.setSort(sort)
        stateChanged()
    }

    private func stateChanged() {
        guard let window = classicWindow else { return }
        onStateChange?(FolderViewState(frame: window.expandedFrame, viewMode: viewMode, sort: model.sortOrder,
                                       isShaded: window.isShaded, columnWidths: columnWidths))
    }

    // MARK: Menu commands

    @objc func openSelection(_ sender: Any?) {
        let selected = content.selectedURLs
        onOpen?(model.items.filter { selected.contains($0.url) })
    }
    @objc func openEnclosingFolder(_ sender: Any?) { onOpenParent?() }
    @objc func viewAsIcons(_ sender: Any?) { setViewMode(.icons) }
    @objc func viewAsList(_ sender: Any?) { setViewMode(.list) }
    @objc func refresh(_ sender: Any?) { model.reload() }
    @objc func sortBy(_ sender: NSMenuItem) {
        if let key = (sender.representedObject as? String).flatMap(SortKey.init) { setSort(FolderSort(key: key)) }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openSelection(_:)): return !content.selectedURLs.isEmpty
        case #selector(openEnclosingFolder(_:)): return folder.path != "/"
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
    func windowDidBecomeKey(_ notification: Notification) { model.refreshIfRemote() }
    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClose?()
    }
}

extension FolderWindowController: NSMenuItemValidation {}

extension URL {
    /// A folder's name without asking the disk, which could be a slow server.
    var nameWithoutDisk: String { lastPathComponent.replacingOccurrences(of: ":", with: "/") }
}

/// The strip saying how many items there are, and the view below it.
final class FolderContainerView: NSView {
    enum Status: Equatable {
        case loading, items(Int)
        case failed(String, isPermission: Bool)
    }

    var onRetry: (() -> Void)?
    var status: Status = .loading { didSet { if status != oldValue { statusChanged() } } }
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
        contentView?.frame = area
        let width = max(0, min(360, area.width - 40))
        messageText.preferredMaxLayoutWidth = width
        let height = message.fittingSize.height
        message.frame = CGRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.palette.content.setFill()
        bounds.fill()
        look.skin.drawInfoBar(in: infoBar)
        let text = switch status {
        case .loading: "Loading…"
        case .items(let count): count == 1 ? "1 item" : "\(count.formatted()) items"
        case .failed: "Not available"
        }
        let font = look.font(.views)
        SkinText.drawLine(SkinText.attributed(text, font: font, color: look.skin.palette.text, alignment: .center), in: infoBar.insetBy(dx: 6, dy: 1), font: font)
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
