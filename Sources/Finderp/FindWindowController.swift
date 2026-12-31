import AppKit
import FinderpCore
import Quartz

/// Find. An ordinary macOS window, like Connect to Server. Commands that change
/// files are left to folder windows, which Show in Folder leads to.
final class FindWindowController: NSWindowController {
    enum Column: String, CaseIterable {
        case name, place, modified, size, kind
        var title: String { self == .place ? "Where" : key?.title ?? "" }
        var key: SortKey? { SortKey(rawValue: rawValue) }
        var width: CGFloat { switch self { case .name: 190; case .place: 170; case .modified: 140; case .size: 65; case .kind: 85 } }
    }

    let field = NSTextField()
    let places = NSPopUpButton()
    let findButton = NSButton(title: "Find", target: nil, action: nil)
    let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    let table = FindTable()
    let status = NSTextField(labelWithString: "")
    let search: FolderSearch
    var onOpen: (([FileItem]) -> Void)?
    var onShow: ((FileItem) -> Void)?
    var onInfo: (([URL]) -> Void)?

    private let spinner = NSProgressIndicator()
    private let showButton = NSButton(title: "Show in Folder", target: nil, action: nil)
    private let look: SkinAppearance
    private let preferences: Preferences
    private let commands: FileCommands
    private var rows: [FileItem] = []
    /// True while the table is being made to match the results.
    private var isUpdating = false
    private var observers: [any NSObjectProtocol] = []

    init(searcher: FileSearcher, look: SkinAppearance, preferences: Preferences, commands: FileCommands) {
        search = FolderSearch(searcher: searcher)
        self.look = look
        self.preferences = preferences
        self.commands = commands
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 420), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Find"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(in: window)
        search.onChange = { [weak self] in self?.update() }
        observers = [
            NotificationCenter.default.addObserver(forName: .filesDidChange, object: commands, queue: nil) { [weak self] notification in
                let change = FileCommands.Change(notification)
                MainActor.assumeIsolated { change?.relocations.forEach { self?.search.relocate($0.old, to: $0.new) } }
            },
            NotificationCenter.default.addObserver(forName: .preferencesDidChange, object: preferences, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            },
            NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            },
        ]
        update()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func build(in window: NSWindow) {
        field.placeholderString = "Part of a name"
        field.setAccessibilityLabel("Name to find")
        places.setAccessibilityLabel("Where to look")
        for (button, action, key) in [(findButton, #selector(find(_:)), "\r"), (stopButton, #selector(stop(_:)), "\u{1B}"), (showButton, #selector(openEnclosingFolder(_:)), "")] {
            button.target = self
            button.action = action
            button.keyEquivalent = key
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail

        for column in Column.allCases {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            c.title = column.title
            c.width = column.width
            c.minWidth = 40
            if column.key != nil { c.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: true) }
            table.addTableColumn(c)
        }
        table.sortDescriptors = [NSSortDescriptor(key: Column.name.rawValue, ascending: true)]
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openClicked(_:))
        table.onReturn = { [weak self] in self?.openSelection(nil) }
        table.setAccessibilityLabel("Items found")
        // Moving to the Trash in the Dock is left to folder windows.
        for isLocal in [true, false] { table.setDraggingSourceOperationMask([.copy, .move, .generic, .link], forLocal: isLocal) }
        table.menu = menu()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder

        let top = NSStackView(views: [field, NSTextField(labelWithString: "in"), places, findButton, stopButton])
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        places.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bottom = NSStackView(views: [status, spinner, showButton])
        let content = NSView()
        for view in [top, scroll, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            ])
        }
        window.contentView = content
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 16), scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 12),
            bottom.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10), bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 160), places.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
        window.setContentSize(CGSize(width: 800, height: 420))
        window.initialFirstResponder = field
        window.center()
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        add("Open", #selector(openSelection(_:)))
        add("Show in Folder", #selector(openEnclosingFolder(_:)))
        add("Get Info", #selector(getInfo(_:)))
        add("Quick Look", #selector(quickLook(_:)))
        menu.addItem(.separator())
        add("Copy", #selector(copy(_:)))
        menu.items.last?.keyEquivalentModifierMask = []
        add("Copy as Pathname", #selector(copyPathname(_:)))
        menu.items.last?.keyEquivalentModifierMask = .option
        menu.items.last?.isAlternate = true
        return menu
    }

    // MARK: Searching

    /// Offers `folder` and everything above it as places to look, if a folder window was in front.
    func show(from folder: URL?) {
        if let folder, search.phase != .looking { offer(folder) } else if places.numberOfItems == 0 { offer(.homeDirectory) }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
    }

    private func offer(_ folder: URL) {
        var urls = FolderPath.hierarchy(of: folder)
        let home = URL.homeDirectory.standardizedFileURL
        if !urls.contains(where: { $0.standardizedFileURL.path == home.path }) { urls.append(home) }
        places.removeAllItems()
        for url in urls {
            // Two folders can have the same name, which `addItem(withTitle:)` would not allow.
            let title = FolderPath.isComputer(url) ? "All Local Disks" : commands.trash.isTrash(url) ? "Trash" : url.displayName
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = url
            places.menu?.addItem(item)
        }
        places.selectItem(at: 0)
    }

    @objc func find(_ sender: Any?) {
        guard let query = NameQuery(field.stringValue), let folder = places.selectedItem?.representedObject as? URL else { return NSSound.beep() }
        search.start(query, in: folder, showHidden: preferences.showsHiddenFiles)
    }

    @objc func stop(_ sender: Any?) { search.stop() }

    private func update() {
        let isLooking = search.phase == .looking
        stopButton.isEnabled = isLooking
        if isLooking { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        status.stringValue = statusText
        if rows != search.items { reload() }
        showSelection()
    }

    private var statusText: String {
        let count = search.items.count, items = count == 1 ? "1 item" : "\(count.formatted()) items"
        let text = switch search.phase {
        case .idle: ""
        case .looking: count == 0 ? "Looking…" : "Looking… \(items) so far"
        case .finished: count == 0 ? "Nothing was found." : "\(items) found."
        case .stopped: "Stopped. \(items) found."
        case .full: "Only \(items) are shown. Typing more of the name would find fewer."
        case .failed(let message): message
        }
        return search.skippedFolders && [.finished, .stopped].contains(search.phase) ? text + " Some folders could not be read." : text
    }

    /// Keeps the selection.
    private func reload() {
        let chosen = Set(selected.map(\.url))
        rows = search.items
        isUpdating = true
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { chosen.contains(rows[$0].url) }), byExtendingSelection: false)
        isUpdating = false
        showSelection()
    }

    private func showSelection() {
        showButton.isEnabled = selected.count == 1
        updatePreview()
    }

    // MARK: Commands

    /// The items a command is for. A right click can be on one that is not selected.
    private var selected: [FileItem] {
        let clicked = table.clickedRow
        if table.isShowingMenu, clicked >= 0, !table.selectedRowIndexes.contains(clicked) { return rows.indices.contains(clicked) ? [rows[clicked]] : [] }
        return table.selectedRowIndexes.filter(rows.indices.contains).map { rows[$0] }
    }

    @objc private func openClicked(_ sender: Any?) { if table.clickedRow >= 0 { openSelection(sender) } }
    @objc func openSelection(_ sender: Any?) { act { onOpen?($0) } }
    /// Show in Folder, which Go > Enclosing Folder does too.
    @objc func openEnclosingFolder(_ sender: Any?) { if selected.count == 1 { onShow?(selected[0]) } else { NSSound.beep() } }
    @objc func getInfo(_ sender: Any?) { act { onInfo?($0.map(\.url)) } }
    @objc func copy(_ sender: Any?) { act { commands.pasteboard.writeFiles($0.map(\.url)) } }
    @objc func copyPathname(_ sender: Any?) {
        act {
            commands.pasteboard.clearContents()
            commands.pasteboard.setString($0.map(\.url.standardizedFileURL.path).joined(separator: "\n"), forType: .string)
        }
    }
    private func act(_ action: ([FileItem]) -> Void) {
        let items = selected
        if items.isEmpty { NSSound.beep() } else { action(items) }
    }

    // MARK: Quick Look

    /// Replaced in tests, which should not show Apple's panel.
    var togglePreview: () -> Void = {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
    }
    /// The panel while it is showing this window's items.
    private weak var preview: QLPreviewPanel?
    private var previewed: [FileItem] = []

    @objc func quickLook(_ sender: Any?) {
        // The panel shows what is selected, so a right click has to select first.
        if table.isShowingMenu, let item = selected.first, let row = rows.firstIndex(of: item), !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        if !selected.isEmpty || preview != nil { togglePreview() } else { NSSound.beep() }
    }

    private func updatePreview() {
        guard let preview, selected != previewed else { return }
        previewed = selected
        preview.reloadData()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            previewed = selected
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
}

extension FindWindowController: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewed.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewed.indices.contains(index) ? previewed[index].url as NSURL : nil
    }

    /// Arrow keys choose other items while the panel has the keyboard.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown, let key = event.specialKey, [.upArrow, .downArrow].contains(key) else { return false }
        table.keyDown(with: event)
        return true
    }
}

extension FindWindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openEnclosingFolder(_:)): return selected.count == 1
        case #selector(quickLook(_:)): return !selected.isEmpty || preview != nil
        case #selector(copyPathname(_:)):
            item.title = selected.count > 1 ? "Copy \(selected.count) Items as Pathnames" : "Copy as Pathname"
            return !selected.isEmpty
        case #selector(openSelection(_:)), #selector(getInfo(_:)), #selector(copy(_:)): return !selected.isEmpty
        default: return true
        }
    }
}

extension FindWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { search.stop() }
}

extension FindWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableViewSelectionDidChange(_ notification: Notification) { if !isUpdating { showSelection() } }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? { rows[row].url as NSURL }
    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        column?.identifier.rawValue == Column.name.rawValue ? rows[row].name : nil
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let first = table.sortDescriptors.first, let key = first.key.flatMap(SortKey.init) else { return }
        search.sortOrder = FolderSort(key: key, ascending: first.ascending)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, let column = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }
        let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? FindCell ?? FindCell(hasIcon: column == .name)
        cell.identifier = tableColumn.identifier
        cell.show(text(rows[row], column), alignment: column == .size ? .right : .left)
        if column == .name { cell.showIcon(of: rows[row], look: look) }
        return cell
    }

    func text(_ item: FileItem, _ column: Column) -> String {
        switch column {
        case .name: preferences.name(of: item)
        case .place: (DirectoryLoader.shownFolder(for: item.url.deletingLastPathComponent()).standardizedFileURL.path as NSString).abbreviatingWithTildeInPath
        case .modified: ListCellView.string(item.modified, relative: preferences.usesRelativeDates)
        case .size: item.sizeToShow.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        case .kind: item.kindDescription
        }
    }
}

final class FindTable: NSTableView {
    var onReturn: (() -> Void)?
    /// True from a right click until its command has run.
    private(set) var isShowingMenu = false

    override func keyDown(with event: NSEvent) {
        if event.isPlainReturn { onReturn?() } else if event.isPlainSpace { quickLookByKey() } else { super.keyDown(with: event) }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        isShowingMenu = true
        super.willOpenMenu(menu, with: event)
    }
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        // The chosen command runs just after the menu closes.
        Task { isShowingMenu = false }
    }
}

private final class FindCell: NSTableCellView {
    private var url: URL?

    init(hasIcon: Bool) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        var start: CGFloat = 2
        if hasIcon {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            addSubview(image)
            imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), image.centerYAnchor.constraint(equalTo: centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16),
            ])
            start = 23
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: start), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, alignment: NSTextAlignment) {
        textField?.stringValue = text
        textField?.alignment = alignment
        textField?.toolTip = text
    }

    func showIcon(of item: FileItem, look: SkinAppearance) {
        url = item.url
        imageView?.image = IconStore.shared.icon(for: item, size: 16, skin: look.skin) { [weak self] image in
            if self?.url == item.url { self?.imageView?.image = image }
        }
    }
}
