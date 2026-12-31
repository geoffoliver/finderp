import AppKit
import FinderpCore

/// Connect to Server. An ordinary macOS window, like Go to Folder.
final class ServerWindowController: NSWindowController {
    enum Row: Equatable {
        case heading(String)
        case recent(String)
        case nearby(NearbyServer)
        /// Said in place of servers.
        case note(String)

        var title: String {
            switch self {
            case .heading(let text), .recent(let text), .note(let text): text
            case .nearby(let server): server.name
            }
        }
        /// Nil if there is nothing here to connect to.
        var address: String? {
            switch self {
            case .recent(let address): address
            case .nearby(let server): server.address
            case .heading, .note: nil
            }
        }
    }

    let field = NSTextField()
    let message = NSTextField(wrappingLabelWithString: "")
    let table = ServerTable()
    private(set) var rows: [Row] = []
    var isConnecting: Bool { connecting != nil }

    private let button = NSButton(title: "Connect", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let connector: ServerConnector
    private let browser: ServerBrowser
    private let preferences: Preferences
    /// Given the places where shares were mounted.
    private let onConnect: ([URL]) -> Void
    private var connecting: Task<Void, Never>?
    private var browsing: Task<Void, Never>?
    private var nearby: NearbyServers?
    /// Whether the list, not the person, is changing the selection.
    private var isUpdating = false

    init(connector: ServerConnector, browser: ServerBrowser, preferences: Preferences, onConnect: @escaping ([URL]) -> Void) {
        self.connector = connector
        self.browser = browser
        self.preferences = preferences
        self.onConnect = onConnect
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 460, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Connect to Server"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(in: window)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func build(in window: NSWindow) {
        field.placeholderString = "smb://server/share"
        field.setAccessibilityLabel("Server address")
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        button.target = self
        button.action = #selector(connect(_:))
        button.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: window, action: #selector(NSWindow.performClose(_:)))
        cancel.keyEquivalent = "\u{1B}"

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("server"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.floatsGroupRows = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(connectToClicked(_:))
        table.setAccessibilityLabel("Servers")
        table.menu = NSMenu()
        table.menu?.addItem(withTitle: "Remove from Recent Servers", action: #selector(forget(_:)), keyEquivalent: "").target = self
        table.onDelete = { [weak self] in self?.forget(nil) }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        // Takes up the room, so the buttons are at the right.
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spinner, space, cancel, button])
        let stack = NSStackView(views: [NSTextField(labelWithString: "Server address:"), field, message, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 460),
            field.widthAnchor.constraint(equalToConstant: 420), message.widthAnchor.constraint(equalToConstant: 420),
            scroll.widthAnchor.constraint(equalToConstant: 420), scroll.heightAnchor.constraint(equalToConstant: 200),
            buttons.widthAnchor.constraint(equalToConstant: 420),
        ])
        window.initialFirstResponder = field
        window.center()
    }

    override func showWindow(_ sender: Any?) {
        // Already open, and perhaps connecting.
        if window?.isVisible != true {
            say("")
            nearby = nil
            update()
            browse()
        }
        window?.makeKeyAndOrderFront(sender)
        if !isConnecting { window?.makeFirstResponder(field) }
    }

    private func say(_ text: String, isProblem: Bool = false) {
        message.stringValue = text
        message.textColor = isProblem ? .systemRed : .secondaryLabelColor
    }

    // MARK: Connecting

    @objc func connect(_ sender: Any?) {
        guard !isConnecting else { return }
        let address: ServerAddress
        do { address = try ServerAddress(typed: field.stringValue) } catch { return say(error.localizedDescription, isProblem: true) }
        say("Connecting to “\(address.name)”…")
        connecting = Task { [weak self, connector] in
            let result: Result<[URL], any Error>
            do { result = .success(try await connector.connect(address.url)) } catch { result = .failure(error) }
            // If the window was closed, it may already be connecting to something else.
            if !Task.isCancelled { self?.finish(address, result) }
        }
        showState()
    }

    private func finish(_ address: ServerAddress, _ result: Result<[URL], any Error>) {
        connecting = nil
        showState()
        switch result {
        case .success(let places):
            field.stringValue = address.text
            preferences.rememberServer(address.text)
            window?.close()
            onConnect(places)
        case .failure(let error):
            say(error is CancellationError ? "" : error.localizedDescription, isProblem: true)
            window?.makeFirstResponder(field)
        }
    }

    private func showState() {
        field.isEnabled = !isConnecting
        table.isEnabled = !isConnecting
        button.isEnabled = !isConnecting
        if isConnecting { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    @objc private func connectToClicked(_ sender: Any?) {
        guard rows.indices.contains(table.clickedRow), let address = rows[table.clickedRow].address else { return }
        field.stringValue = address
        connect(sender)
    }

    // MARK: The list

    private func browse() {
        browsing?.cancel()
        browsing = Task { [weak self, browser] in
            for await servers in browser.servers() {
                guard !Task.isCancelled, let self else { return }
                nearby = servers
                update()
            }
        }
    }

    private func update() {
        let selected = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        let recent = preferences.recentServers
        rows = recent.isEmpty ? [] : [.heading("Recent Servers")] + recent.map(Row.recent)
        rows.append(.heading("Nearby"))
        switch nearby {
        case nil, .found([]): rows.append(.note("Looking for servers…"))
        case .found(let servers): rows += servers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(Row.nearby)
        case .notAllowed: rows.append(.note("To see servers here, allow Finderp in System Settings > Privacy & Security > Local Network."))
        }
        isUpdating = true
        defer { isUpdating = false }
        table.reloadData()
        if let row = selected.flatMap(rows.firstIndex) { table.selectRowIndexes([row], byExtendingSelection: false) } else { table.deselectAll(nil) }
    }

    /// The recent server that was right-clicked, or else the selected one.
    private var forgettable: String? {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard !isConnecting, rows.indices.contains(row), case .recent(let address) = rows[row] else { return nil }
        return address
    }

    @objc func forget(_ sender: Any?) {
        guard let address = forgettable else { return }
        preferences.forgetServer(address)
        update()
    }
}

extension ServerWindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action != #selector(forget(_:)) || forgettable != nil }
}

extension ServerWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        browsing?.cancel()
        browsing = nil
        connecting?.cancel()
        connecting = nil
        showState()
        // A password typed here should not still be there next time.
        field.stringValue = (try? ServerAddress(typed: field.stringValue))?.text ?? ""
    }
}

extension ServerWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { if case .heading = rows[row] { true } else { false } }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].address != nil }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: rows[row].title)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = rows[row].title
        switch rows[row] {
        case .heading: label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        case .note:
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
        case .recent, .nearby: break
        }
        let cell = NSTableCellView()
        cell.textField = label
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, rows.indices.contains(table.selectedRow), let address = rows[table.selectedRow].address else { return }
        field.stringValue = address
        if !isConnecting { say("") }
    }
}

/// A list where Delete removes the selected row.
final class ServerTable: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if [51, 117].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { onDelete?() } else { super.keyDown(with: event) }
    }
}
