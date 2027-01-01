import AppKit
import FinderpCore
import FinderpSkin

/// An ordinary macOS settings window. Skins do not apply to it.
final class SettingsWindowController: NSWindowController {
    init(look: SkinAppearance, preferences: Preferences, diskAccess: DiskAccess = .granted, updates: Updates? = nil) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let panes: [(String, String, NSViewController)] = [
            ("General", "gearshape", GeneralSettings(preferences, diskAccess: diskAccess, updates: updates)),
            ("Views", "square.grid.2x2", ViewSettings(preferences)),
            ("Appearance", "paintbrush", AppearanceSettings(look)),
        ]
        for (title, symbol, pane) in panes {
            pane.title = title
            let tab = NSTabViewItem(viewController: pane)
            tab.label = title
            tab.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(tab)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// Lays out rows of a right-aligned label and its controls.
class SettingsPane: NSViewController {
    let grid = NSGridView()

    override func loadView() {
        view = NSView()
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
        build()
        if grid.numberOfColumns > 0 { grid.column(at: 0).xPlacement = .trailing }
        // Wider only if a row needs it.
        let width = view.widthAnchor.constraint(equalToConstant: 520)
        width.priority = .defaultLow
        NSLayoutConstraint.activate([
            width, view.widthAnchor.constraint(greaterThanOrEqualToConstant: 520),
            view.widthAnchor.constraint(greaterThanOrEqualTo: grid.widthAnchor, constant: 40),
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
        refresh()
        // The window takes this size when the pane is chosen.
        preferredContentSize = view.fittingSize
    }

    func build() {}
    func refresh() {}

    func row(_ title: String, _ controls: [NSView]) {
        let label = NSTextField(labelWithString: title)
        let stack = NSStackView(views: controls)
        stack.alignment = .firstBaseline
        grid.addRow(with: [title.isEmpty ? NSGridCell.emptyContentView : label, controls.count == 1 ? controls[0] : stack])
    }
}

final class GeneralSettings: SettingsPane {
    private let preferences: Preferences
    private let diskAccess: DiskAccess
    private let updates: Updates?
    let checksForUpdates = NSButton(checkboxWithTitle: "Check for updates automatically", target: nil, action: nil)
    let accessState = NSTextField(labelWithString: "")
    let accessButton = NSButton(title: "Open System Settings…", target: nil, action: nil)
    private let command: TerminalCommand
    let commandState = NSTextField(labelWithString: "")
    let commandButton = NSButton(title: "Install", target: nil, action: nil)
    let folder = NSPopUpButton()
    let reuses = NSButton(checkboxWithTitle: "Uses the same window", target: nil, action: nil)
    let collapses = NSButton(checkboxWithTitle: "Collapses the window", target: nil, action: nil)
    let extensions = NSButton(checkboxWithTitle: "Show all file name extensions", target: nil, action: nil)
    let springs = NSButton(checkboxWithTitle: "Open folders when dragging over them", target: nil, action: nil)
    let springDelay = NSSlider(value: 0.7, minValue: 0.2, maxValue: 2, target: nil, action: nil)

    init(_ preferences: Preferences, diskAccess: DiskAccess = .granted, updates: Updates? = nil, command: TerminalCommand = .system) {
        self.command = command
        self.preferences = preferences
        self.diskAccess = diskAccess
        self.updates = updates
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func build() {
        folder.target = self
        folder.action = #selector(folderChosen)
        folder.setAccessibilityLabel("New windows show")
        row("New windows show:", [folder])
        for box in [reuses, collapses, extensions] {
            box.target = self
            box.action = #selector(boxChanged)
        }
        row("Opening a folder:", [reuses])
        row("Double-clicking a title bar:", [collapses])
        row("File names:", [extensions])
        springs.target = self
        springs.action = #selector(springsChanged)
        springDelay.target = self
        springDelay.action = #selector(springsChanged)
        springDelay.isContinuous = false
        springDelay.setAccessibilityLabel("Delay before opening")
        springDelay.widthAnchor.constraint(equalToConstant: 160).isActive = true
        row("Spring-loaded folders:", [springs])
        row("Delay:", [NSTextField(labelWithString: "Short"), springDelay, NSTextField(labelWithString: "Long")])
        accessButton.target = self
        accessButton.action = #selector(openAccess)
        row("Full Disk Access:", [accessState, accessButton])
        commandButton.target = self
        commandButton.action = #selector(installCommand)
        commandButton.toolTip = "Then “finderp .” in Terminal opens the current folder."
        row("Terminal command:", [commandState, commandButton])
        if updates != nil {
            checksForUpdates.target = self
            checksForUpdates.action = #selector(updatesChanged)
            row("Updates:", [checksForUpdates])
        }
        // It changes only in System Settings, so look again on coming back.
        NotificationCenter.default.addObserver(self, selector: #selector(showAccess), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        showAccess()
        showCommand()
        showUpdates()
    }

    private func showCommand() {
        let state = command.state
        commandState.stringValue = switch state {
        case .missing: "Not installed"
        case .installed: "finderp"
        case .elsewhere: "Opens another copy of Finderp"
        case .taken: "Another program is named finderp"
        }
        commandButton.title = state == .installed ? "Installed" : "Install"
        commandButton.isEnabled = state != .installed && state != .taken
    }

    @objc private func installCommand() {
        do { try command.install() } catch { explain("The finderp command was not installed.", error.localizedDescription) }
        showCommand()
    }

    /// Replaced in tests.
    var explain: (String, String) -> Void = { message, info in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = info
        alert.runModal()
    }

    private func showUpdates() { checksForUpdates.state = updates?.isAutomatic() == true ? .on : .off }
    @objc private func updatesChanged() { updates?.setAutomatic(checksForUpdates.state == .on) }
    @objc private func openAccess() { diskAccess.openSettings() }
    @objc private func showAccess() { accessState.stringValue = diskAccess.isOn() ? "On" : "Off" }

    override func refresh() {
        reuses.state = preferences.reusesWindow ? .on : .off
        collapses.state = preferences.collapsesOnDoubleClick ? .on : .off
        extensions.state = preferences.showsExtensions ? .on : .off
        springs.state = preferences.springsFolders ? .on : .off
        springDelay.doubleValue = preferences.springDelay
        springDelay.isEnabled = preferences.springsFolders
        showAccess()
        showCommand()
        showUpdates()
        let chosen = preferences.newWindowFolder, home = URL.homeDirectory
        var choices = [FolderPath.computer, URL(fileURLWithPath: "/"), home, home.appending(path: "Desktop"), home.appending(path: "Documents"), URL(fileURLWithPath: "/Applications")]
        if !choices.contains(where: { $0.path == chosen.path }) { choices.append(chosen) }
        folder.removeAllItems()
        for url in choices {
            let item = NSMenuItem(title: url.displayName, action: nil, keyEquivalent: "")
            item.representedObject = url
            folder.menu?.addItem(item)
        }
        folder.menu?.addItem(.separator())
        folder.menu?.addItem(withTitle: "Other…", action: nil, keyEquivalent: "")
        folder.selectItem(at: choices.firstIndex { $0.path == chosen.path } ?? 0)
    }

    @objc private func boxChanged() {
        preferences.reusesWindow = reuses.state == .on
        preferences.collapsesOnDoubleClick = collapses.state == .on
        preferences.showsExtensions = extensions.state == .on
    }

    @objc private func springsChanged() {
        preferences.springsFolders = springs.state == .on
        preferences.springDelay = springDelay.doubleValue
        springDelay.isEnabled = preferences.springsFolders
    }

    @objc private func folderChosen() {
        if let url = folder.selectedItem?.representedObject as? URL {
            preferences.newWindowFolder = url
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { preferences.newWindowFolder = url }
        refresh()
    }
}

final class ViewSettings: SettingsPane {
    private let preferences: Preferences
    let iconSize = NSPopUpButton()
    private lazy var tight = NSButton(radioButtonWithTitle: "Tight (more items)", target: self, action: #selector(spacingChanged))
    private lazy var wide = NSButton(radioButtonWithTitle: "Wide (neater arrangement)", target: self, action: #selector(spacingChanged))
    private lazy var relative = NSButton(checkboxWithTitle: "Use relative dates, such as “Today”", target: self, action: #selector(datesChanged))
    let sizes = NSButton(checkboxWithTitle: "Calculate folder sizes", target: nil, action: nil)
    private lazy var columns = Preferences.optionalColumns.map { ($0, NSButton(checkboxWithTitle: $0.title, target: self, action: #selector(columnsChanged))) }

    init(_ preferences: Preferences) {
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func build() {
        iconSize.addItems(withTitles: Preferences.iconSizes.map(\.name))
        iconSize.target = self
        iconSize.action = #selector(sizeChanged)
        iconSize.setAccessibilityLabel("Icon size")
        row("Icon size:", [iconSize])
        row("Icon grid spacing:", [tight])
        row("", [wide])
        row("List views:", [relative])
        sizes.target = self
        sizes.action = #selector(folderSizesChanged)
        sizes.toolTip = "Only for folders on this Mac’s own disks, not on servers."
        row("", [sizes])
        for (i, column) in columns.enumerated() { row(i == 0 ? "Show columns:" : "", [column.1]) }
    }

    override func refresh() {
        iconSize.selectItem(at: Preferences.iconSizes.firstIndex { $0.size == preferences.iconSize } ?? 0)
        tight.state = preferences.gridSpacing == .tight ? .on : .off
        wide.state = preferences.gridSpacing == .wide ? .on : .off
        relative.state = preferences.usesRelativeDates ? .on : .off
        sizes.state = preferences.calculatesFolderSizes ? .on : .off
        for (key, box) in columns { box.state = preferences.columns.contains(key) ? .on : .off }
    }

    @objc private func spacingChanged(_ sender: NSButton) {
        preferences.gridSpacing = sender == tight ? .tight : .wide
        refresh()
    }
    @objc private func sizeChanged() { preferences.iconSize = Preferences.iconSizes[iconSize.indexOfSelectedItem].size }
    @objc private func datesChanged() { preferences.usesRelativeDates = relative.state == .on }
    @objc private func folderSizesChanged() { preferences.calculatesFolderSizes = sizes.state == .on }
    @objc private func columnsChanged() { preferences.columns = Set(columns.filter { $0.1.state == .on }.map(\.0)) }
}

/// The skin, and fonts for it.
final class AppearanceSettings: SettingsPane {
    @MainActor private final class Row {
        let role: FontRole
        let family = NSPopUpButton(), size = NSPopUpButton()
        let smooth = NSButton(checkboxWithTitle: "Smooth text", target: nil, action: nil)
        let note = NSTextField(labelWithString: "")
        init(_ role: FontRole) { self.role = role }
    }

    private static let sizes = [9, 10, 11, 12, 13, 14, 16, 18, 24]
    let skin = NSPopUpButton()
    private let look: SkinAppearance
    private let rows = FontRole.allCases.map { Row($0) }
    private var observer: (any NSObjectProtocol)?

    init(_ look: SkinAppearance) {
        self.look = look
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func build() {
        skin.addItems(withTitles: SkinAppearance.skins.map(\.name))
        skin.target = self
        skin.action = #selector(skinChosen)
        skin.setAccessibilityLabel("Windows look like")
        row("Windows look like:", [skin])
        for row in rows {
            for control in [row.family, row.size, row.smooth] as [NSControl] {
                control.target = self
                control.action = #selector(changed)
            }
            row.family.widthAnchor.constraint(equalToConstant: 180).isActive = true
            row.note.textColor = .secondaryLabelColor
            row.note.font = .systemFont(ofSize: 11)
            self.row(row.role == .system ? "Title bars:" : "Names and lists:", [row.family, row.size, row.smooth])
            self.row("", [row.note])
        }
        observer = NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    override func refresh() {
        skin.selectItem(at: SkinAppearance.skins.firstIndex { $0.id == look.skin.id } ?? 0)
        let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
        for row in rows {
            let standard = look.skin.defaultFonts[row.role], choice = look.choice(for: row.role), current = choice ?? standard
            row.family.removeAllItems()
            row.family.addItem(withTitle: "Default (\(standard.family))")
            row.family.menu?.addItem(.separator())
            // Keeps a chosen font in the list even if it has been removed.
            let all = families.contains(current.family) || choice == nil ? families : [current.family] + families
            for name in all { row.family.menu?.addItem(withTitle: name, action: nil, keyEquivalent: "").representedObject = name }
            if let choice, choice.family != standard.family,
               let index = row.family.itemArray.firstIndex(where: { $0.representedObject as? String == choice.family }) {
                row.family.selectItem(at: index)
            } else {
                row.family.selectItem(at: 0)
            }
            row.size.removeAllItems()
            row.size.addItems(withTitles: Set(Self.sizes + [Int(current.size)]).sorted().map(String.init))
            row.size.selectItem(withTitle: String(Int(current.size)))
            row.smooth.state = current.smooth ? .on : .off
            let font = look.font(row.role)
            row.note.stringValue = font.isFallback ? "\(font.requested) isn’t installed. Using \(font.family ?? "the macOS system font")." : " "
        }
    }

    @objc private func skinChosen() { look.choose(SkinAppearance.skins[skin.indexOfSelectedItem].id) }

    @objc private func changed(_ sender: NSControl) {
        guard let row = rows.first(where: { [$0.family, $0.size, $0.smooth].contains(sender) }) else { return }
        let standard = look.skin.defaultFonts[row.role]
        let choice = FontChoice(family: row.family.selectedItem?.representedObject as? String ?? standard.family,
                                size: Double(row.size.titleOfSelectedItem ?? "") ?? standard.size, smooth: row.smooth.state == .on)
        look.setChoice(choice == standard ? nil : choice, for: row.role)
    }
}
