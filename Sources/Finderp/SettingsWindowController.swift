import AppKit
import FinderpSkin

/// Font choices for the current skin.
final class SettingsWindowController: NSWindowController {
    @MainActor private final class Row {
        let role: FontRole
        let family = NSPopUpButton(), size = NSPopUpButton()
        let smooth = NSButton(checkboxWithTitle: "Smooth text", target: nil, action: nil)
        let note = NSTextField(labelWithString: "")
        init(_ role: FontRole) { self.role = role }
    }

    private static let sizes = [9, 10, 11, 12, 13, 14, 16, 18, 24]
    private let look: SkinAppearance
    private let rows = FontRole.allCases.map { Row($0) }
    private var observer: (any NSObjectProtocol)?

    init(look: SkinAppearance) {
        self.look = look
        let content = NSView()
        let window = ClassicWindow(frame: CGRect(x: 0, y: 0, width: 480, height: 230), content: content, appearance: look, resizable: false)
        super.init(window: window)
        window.title = "Finderp Settings"

        var cells: [[NSView]] = []
        for row in rows {
            for control in [row.family, row.size, row.smooth] as [NSControl] {
                control.target = self
                control.action = #selector(changed)
            }
            row.family.widthAnchor.constraint(equalToConstant: 190).isActive = true
            row.note.textColor = .secondaryLabelColor
            row.note.font = .systemFont(ofSize: 11)
            let label = NSTextField(labelWithString: row.role == .system ? "Title bars:" : "Names and lists:")
            cells.append([label, row.family, row.size, row.smooth])
            cells.append([NSGridCell.emptyContentView, row.note, NSGridCell.emptyContentView, NSGridCell.emptyContentView])
            row.note.lineBreakMode = .byTruncatingTail
            row.note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let grid = NSGridView(views: cells)
        grid.rowSpacing = 6
        // Notes run under all the controls, not just the font menu.
        for i in rows.indices { grid.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 2 * i + 1, length: 1)) }
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for i in rows.indices { grid.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: i * 2 + 1, length: 1)) }
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        observer = NotificationCenter.default.addObserver(forName: .skinAppearanceDidChange, object: look, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
        let fit = grid.fittingSize, m = look.skin.metrics
        window.setContentSize(CGSize(width: ceil(fit.width) + 40 + 2 * m.border, height: ceil(fit.height) + 40 + m.titleBarHeight + m.border))
        window.center()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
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

    @objc private func changed(_ sender: NSControl) {
        guard let row = rows.first(where: { [$0.family, $0.size, $0.smooth].contains(sender) }) else { return }
        let standard = look.skin.defaultFonts[row.role]
        let choice = FontChoice(family: row.family.selectedItem?.representedObject as? String ?? standard.family,
                                size: Double(row.size.titleOfSelectedItem ?? "") ?? standard.size, smooth: row.smooth.state == .on)
        look.setChoice(choice == standard ? nil : choice, for: row.role)
    }
}
