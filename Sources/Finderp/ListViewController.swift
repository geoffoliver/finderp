import AppKit
import FinderpCore
import FinderpSkin

final class ListViewController: NSViewController, FolderContent, NSTableViewDataSource, NSTableViewDelegate {
    var onOpen: (([FileItem]) -> Void)?
    var onSort: ((FolderSort) -> Void)?
    var onColumnsChange: (() -> Void)?

    private static let columns: [(key: SortKey, title: String, width: CGFloat)] = [
        (.name, "Name", 220), (.modified, "Date Modified", 140), (.size, "Size", 70), (.kind, "Kind", 130),
    ]

    private let look: SkinAppearance
    private let table = NSTableView()
    private var items: [FileItem] = []
    private var isSettingUp = true

    init(look: SkinAppearance, sort: FolderSort, columnWidths: [String: Double]?) {
        self.look = look
        super.init(nibName: nil, bundle: nil)
        for column in Self.columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.key.rawValue))
            c.headerCell = SkinnedHeaderCell(title: column.title, look: look)
            c.minWidth = 40
            c.width = columnWidths?[column.key.rawValue].map { CGFloat($0) } ?? column.width
            c.sortDescriptorPrototype = NSSortDescriptor(key: column.key.rawValue, ascending: true)
            table.addTableColumn(c)
        }
        table.sortDescriptors = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        isSettingUp = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        table.style = .plain
        table.headerView = SkinnedHeaderView(look: look)
        table.cornerView = SkinnedCornerView(look: look)
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = .zero
        table.backgroundColor = look.skin.palette.content
        table.gridStyleMask = []
        table.focusRingType = .none
        table.rowHeight = rowHeight
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        view = SkinnedScrollView(document: table, look: look)
    }

    private var rowHeight: CGFloat { max(18, SkinText.lineHeight(look.font(.views)) + 4) }

    var focusView: NSView { table }
    var columnWidths: [String: Double] {
        Dictionary(uniqueKeysWithValues: table.tableColumns.map { ($0.identifier.rawValue, Double($0.width)) })
    }

    var idealSize: CGSize {
        let bar = look.skin.metrics.scrollerWidth
        return CGSize(width: table.tableColumns.reduce(0) { $0 + $1.width } + bar,
                      height: CGFloat(items.count) * table.rowHeight + look.skin.metrics.headerHeight + bar)
    }

    var selectedURLs: Set<URL> {
        get { Set(table.selectedRowIndexes.map { items[$0].url }) }
        set { table.selectRowIndexes(IndexSet(items.indices.filter { newValue.contains(items[$0].url) }), byExtendingSelection: false) }
    }

    func show(_ new: [FileItem]) {
        _ = view
        guard new != items else { return }
        let selection = selectedURLs
        items = new
        table.reloadData()
        selectedURLs = selection
    }

    func setSort(_ sort: FolderSort) {
        let wanted = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        if table.sortDescriptors != wanted { table.sortDescriptors = wanted }
    }

    func appearanceChanged() {
        table.rowHeight = rowHeight
        let selection = selectedURLs
        table.reloadData()
        selectedURLs = selection
        table.headerView?.needsDisplay = true
    }

    @objc private func doubleClicked() {
        if table.clickedRow >= 0 { onOpen?(table.selectedRowIndexes.map { items[$0] }) }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, let key = SortKey(rawValue: column.identifier.rawValue) else { return nil }
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? ListCellView ?? ListCellView()
        cell.identifier = column.identifier
        cell.show(items[row], key: key, look: look)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SkinnedRowView(look: look) }

    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        column?.identifier.rawValue == SortKey.name.rawValue ? items[row].name : nil
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard !isSettingUp, let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init) else { return }
        onSort?(FolderSort(key: key, ascending: d.ascending))
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        if !isSettingUp { onColumnsChange?() }
    }
}

final class SkinnedRowView: NSTableRowView {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool { didSet { subviews.forEach { $0.needsDisplay = true } } }
    override func drawSelection(in dirtyRect: NSRect) {
        look.skin.palette.rowSelection.setFill()
        bounds.fill()
    }
}

final class ListCellView: NSView {
    private static let dates: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private var item: FileItem?
    private var key = SortKey.name
    private var look: SkinAppearance?
    private var icon: NSImage?
    private var text = ""

    override var isFlipped: Bool { true }

    func show(_ item: FileItem, key: SortKey, look: SkinAppearance) {
        self.item = item
        self.key = key
        self.look = look
        icon = nil
        switch key {
        case .name:
            text = item.name
            icon = IconStore.shared.icon(for: item, skin: look.skin) { [weak self] image in
                guard self?.item?.url == item.url else { return }
                self?.icon = image
                self?.needsDisplay = true
            }
        case .size: text = item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        case .kind: text = item.kindDescription
        case .modified: text = item.modified.map {
            // Geneva has no narrow space, which macOS puts before AM and PM.
            Self.dates.string(from: $0).replacingOccurrences(of: "\u{202F}", with: " ")
        } ?? "—"
        }
        toolTip = key == .name ? item.name : nil
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let look, let item else { return }
        let selected = (superview as? NSTableRowView)?.isSelected == true
        var rect = bounds.insetBy(dx: 6, dy: 0)
        if key == .name {
            icon?.drawIcon(in: CGRect(x: 4, y: floor((bounds.height - 16) / 2), width: 16, height: 16), selected: selected)
            rect = CGRect(x: 24, y: 0, width: max(0, bounds.width - 28), height: bounds.height)
        }
        let p = look.skin.palette, font = look.font(.views)
        let string = SkinText.attributed(text, font: font, color: selected ? p.rowSelectedText : p.text,
                                         alignment: key == .size ? .right : .left, slanted: key == .name && item.isAlias)
        SkinText.drawLine(string, in: rect, font: font)
    }
}

final class SkinnedHeaderView: NSTableHeaderView {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: CGRect(x: 0, y: 0, width: 100, height: look.skin.metrics.headerHeight))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        let sort = table.sortDescriptors.first, font = look.font(.views)
        var end: CGFloat = 0
        for (i, column) in table.tableColumns.enumerated() {
            let rect = headerRect(ofColumn: i)
            look.skin.drawHeaderCell(column.title, in: rect, sorted: sort?.key == column.identifier.rawValue, ascending: sort?.ascending ?? true, font: font)
            end = max(end, rect.maxX)
        }
        if end < bounds.maxX {
            look.skin.drawHeaderCell("", in: CGRect(x: end, y: 0, width: bounds.maxX - end + 1, height: bounds.height), sorted: false, ascending: true, font: font)
        }
    }
}

/// Keeps the title for accessibility. `SkinnedHeaderView` does the drawing.
final class SkinnedHeaderCell: NSTableHeaderCell {
    init(title: String, look: SkinAppearance) { super.init(textCell: title) }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
}

final class SkinnedCornerView: NSView {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: CGRect(x: 0, y: 0, width: 16, height: look.skin.metrics.headerHeight))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        look.skin.drawHeaderCell("", in: CGRect(x: 0, y: 0, width: bounds.width + 1, height: bounds.height), sorted: false, ascending: true, font: look.font(.views))
    }
}
