import AppKit
import FinderpCore
import FinderpSkin

final class ListViewController: NSViewController, FolderContent, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onOpen: (([FileItem]) -> Void)?
    var onSelectionChange: (() -> Void)?
    var contextMenu: ((Bool) -> NSMenu)?
    let renamer: Renamer
    var onSort: ((FolderSort) -> Void)?
    var onColumnsChange: (() -> Void)?

    private static let columns: [(key: SortKey, width: CGFloat)] = [(.name, 214), (.modified, 178), (.created, 178), (.size, 66), (.kind, 130)]

    private let look: SkinAppearance
    private let preferences: Preferences
    private let table = ListOutlineView()
    private var tree: FolderTree?
    private var rows: [FolderTree.Row] = []
    private var shownSort: FolderSort?
    private var isSettingUp = true
    /// True while the table is being made to match the tree.
    private var isMatching = false

    init(look: SkinAppearance, preferences: Preferences, sort: FolderSort, columnWidths: [String: Double]?) {
        self.look = look
        self.preferences = preferences
        renamer = Renamer(look: look)
        super.init(nibName: nil, bundle: nil)
        for column in Self.columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.key.rawValue))
            c.headerCell = SkinnedHeaderCell(title: column.key.title, look: look)
            c.minWidth = 40
            c.width = columnWidths?[column.key.rawValue].map { CGFloat($0) } ?? column.width
            c.sortDescriptorPrototype = NSSortDescriptor(key: column.key.rawValue, ascending: true)
            table.addTableColumn(c)
            c.isHidden = !isShown(column.key)
        }
        table.outlineTableColumn = table.tableColumns.first
        table.sortDescriptors = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        isSettingUp = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func isShown(_ key: SortKey) -> Bool { key == .name || preferences.columns.contains(key) }

    override func loadView() {
        table.look = look
        table.style = .plain
        table.headerView = SkinnedHeaderView(look: look)
        let sortButton = SortButtonView(look: look)
        sortButton.sort = { [weak table] in table?.sort ?? FolderSort() }
        sortButton.onPress = { [weak self] in
            guard let self else { return }
            onSort?(FolderSort(key: table.sort.key, ascending: !table.sort.ascending))
        }
        table.cornerView = sortButton
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes(DropHandler.types)
        for isLocal in [true, false] { table.setDraggingSourceOperationMask(.offered, forLocal: isLocal) }
        table.drop = { [weak self] in self?.drop }
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.autoresizesOutlineColumn = false
        table.indentationPerLevel = 0
        table.floatsGroupRows = false
        table.intercellSpacing = .zero
        table.backgroundColor = look.skin.palette.list
        table.gridStyleMask = []
        table.focusRingType = .none
        table.rowHeight = rowHeight
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onExpand = { [weak self] nodes, expand, deep in
            if expand { self?.tree?.expand(nodes, deep: deep) } else { self?.tree?.collapse(nodes, deep: deep) }
        }
        table.contextMenu = { [weak self] in self?.contextMenu?($0) }
        table.willClick = { [weak self] in self?.renamer.end(commit: true) }
        table.willType = { [weak self] in self?.renamer.cancelClick() }
        table.nameClicked = { [weak self] in if let url = self?.table.node(at: $0)?.item?.url { self?.renamer.nameClicked(url) } }
        renamer.onChange = { [weak self] in self?.markRenamed() }
        let scroll = SkinnedScrollView(document: table, look: look)
        scroll.backgroundColor = look.skin.palette.list
        view = scroll
    }

    /// As the skin's system had, or more for larger fonts.
    private var rowHeight: CGFloat {
        let list = look.skin.metrics.list
        return max(list.rowHeight, SkinText.lineHeight(look.font(.views)) + 4 + list.rowLine)
    }

    var focusView: NSView { table }
    var columnWidths: [String: Double] {
        Dictionary(uniqueKeysWithValues: table.tableColumns.map { ($0.identifier.rawValue, Double($0.width)) })
    }

    var idealSize: CGSize {
        let bar = look.skin.metrics.scrollerWidth
        // The headings' top line is over the strip above, so it is left out.
        return CGSize(width: table.tableColumns.reduce(0) { $1.isHidden ? $0 : $0 + $1.width } + bar,
                      height: CGFloat(table.numberOfRows) * table.rowHeight + look.skin.metrics.headerHeight - 1 + bar)
    }

    var selectedURLs: Set<URL> {
        get { Set(table.selectedRowIndexes.compactMap { table.node(at: $0)?.item?.url }) }
        set {
            guard !newValue.isEmpty || !table.selectedRowIndexes.isEmpty else { return }
            let chosen = (0..<table.numberOfRows).filter { table.node(at: $0)?.item.map { newValue.contains($0.url) } ?? false }
            table.selectRowIndexes(IndexSet(chosen), byExtendingSelection: false)
        }
    }

    func scrollToSelection() { if let row = table.selectedRowIndexes.first { table.scrollRowToVisible(row) } }

    // MARK: Dragging

    var drop: DropHandler?
    var onTrash: (([URL]) -> Void)?
    var dropTarget: URL? { didSet { if dropTarget != oldValue { markDropTarget() } } }
    private var dragged: [URL] = []

    func dragBegan(_ urls: [URL]) {
        dragged = urls
        table.didDrag = true
        renamer.cancelClick()
    }

    func dragEnded(_ operation: NSDragOperation) {
        let urls = dragged
        dragged = []
        if operation == .delete, !urls.isEmpty { onTrash?(urls) }
    }

    private func markDropTarget() {
        let name = table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
        table.enumerateAvailableRowViews { _, row in
            (table.view(atColumn: name, row: row, makeIfNecessary: false) as? ListCellView)?.isDropTarget = isDropTarget(table.node(at: row))
        }
    }

    private func isDropTarget(_ node: FolderTree.Node?) -> Bool { dropTarget != nil && node?.item?.url == dropTarget }

    func outlineView(_ view: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        (item as? FolderTree.Node)?.item?.url as NSURL?
    }
    func outlineView(_ view: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forItems items: [Any]) {
        dragBegan(items.compactMap { ($0 as? FolderTree.Node)?.item?.url })
    }
    func outlineView(_ view: NSOutlineView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        dragEnded(operation)
    }

    // MARK: Renaming

    func beginRenaming(_ url: URL, typed: String?) {
        if let place = namePlace(url) { renamer.begin(url, typed: typed, in: table, centered: false, place: place) }
    }

    private func namePlace(_ url: URL) -> CGRect? {
        guard let row = (0..<table.numberOfRows).first(where: { table.node(at: $0)?.item?.url == url }), let node = table.node(at: row) else { return nil }
        let cell = table.frameOfCell(atColumn: 0, row: row), start = ListLayout(depth: node.depth, height: cell.height, in: look).text
        return CGRect(x: cell.minX + start, y: cell.minY, width: max(0, cell.width - start), height: cell.height - look.skin.metrics.list.rowLine)
    }

    private func markRenamed() {
        let name = table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
        table.enumerateAvailableRowViews { _, row in
            (table.view(atColumn: name, row: row, makeIfNecessary: false) as? ListCellView)?.hidesName = isRenamed(table.node(at: row))
        }
    }

    private func isRenamed(_ node: FolderTree.Node?) -> Bool { renamer.url != nil && node?.item?.url == renamer.url }

    func iconFrame(for url: URL) -> CGRect? {
        let path = url.standardizedFileURL.path
        guard let row = (0..<table.numberOfRows).first(where: { table.node(at: $0)?.item?.url.standardizedFileURL.path == path }),
              let node = table.node(at: row) else { return nil }
        let cell = table.frameOfCell(atColumn: 0, row: row), icon = ListLayout(depth: node.depth, height: cell.height, in: look).icon
        return table.onScreen(icon.offsetBy(dx: cell.minX, dy: cell.minY))
    }

    /// Keeps the selection, and whichever item is at the top of the window.
    func show(_ tree: FolderTree) {
        _ = view
        self.tree = tree
        let new = tree.rows
        guard new != rows else { return }
        let selection = selectedURLs, anchor = shownSort == tree.sortOrder ? topItem() : nil
        rows = new
        shownSort = tree.sortOrder
        isMatching = true
        table.reloadData()
        for node in tree.visibleNodes where node.isExpandable && node.isExpanded != table.isItemExpanded(node) {
            if node.isExpanded { table.expandItem(node) } else { table.collapseItem(node) }
        }
        isMatching = false
        selectedURLs = selection
        if let anchor { scroll(anchor) }
        if let url = renamer.url { renamer.reposition(namePlace(url)) }
    }

    private func topItem() -> (node: FolderTree.Node, offset: CGFloat)? {
        guard let clip = table.enclosingScrollView?.contentView else { return nil }
        let top = clip.bounds.minY + clip.contentInsets.top
        // At the very top, anything new above should be seen.
        guard top > 0 else { return nil }
        let row = table.row(at: CGPoint(x: 1, y: top))
        return table.node(at: row).map { ($0, top - table.rect(ofRow: row).minY) }
    }

    private func scroll(_ anchor: (node: FolderTree.Node, offset: CGFloat)) {
        let row = table.row(forItem: anchor.node)
        guard row >= 0, let scroll = table.enclosingScrollView else { return }
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y = table.rect(ofRow: row).minY + anchor.offset - clip.contentInsets.top
        guard bounds.minY != clip.bounds.minY else { return }
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }

    func setSort(_ sort: FolderSort) {
        let wanted = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        if table.sortDescriptors != wanted { table.sortDescriptors = wanted }
        redraw()
    }

    /// For changes to the sorted column, which is darker all the way down.
    private func redraw() {
        table.needsDisplay = true
        table.headerView?.needsDisplay = true
        table.cornerView?.needsDisplay = true
        table.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
    }

    func appearanceChanged() {
        table.backgroundColor = look.skin.palette.list
        table.enclosingScrollView?.backgroundColor = look.skin.palette.list
        table.rowHeight = rowHeight
        for column in table.tableColumns { column.isHidden = SortKey(rawValue: column.identifier.rawValue).map { !isShown($0) } ?? false }
        let selection = selectedURLs
        table.reloadData()
        selectedURLs = selection
        redraw()
        if let url = renamer.url { renamer.reposition(namePlace(url)) }
    }

    func openFoldersChanged() {
        let name = table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
        table.enumerateAvailableRowViews { _, row in
            guard let node = table.node(at: row), node.item?.kind == .folder else { return }
            (table.view(atColumn: name, row: row, makeIfNecessary: false) as? ListCellView)?.show(node, key: .name, look: look, preferences: preferences)
        }
    }

    @objc private func doubleClicked() {
        guard table.node(at: table.clickedRow)?.item != nil else { return }
        onOpen?(table.selectedRowIndexes.compactMap { table.node(at: $0)?.item })
    }

    // MARK: Table

    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { children(of: item).count }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { children(of: item)[index] }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? FolderTree.Node)?.isExpandable ?? false }
    private func children(of item: Any?) -> [FolderTree.Node] { item == nil ? tree?.topNodes ?? [] : (item as? FolderTree.Node)?.children ?? [] }

    /// Notes run across every column, since few would fit in one.
    func outlineView(_ view: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? FolderTree.Node)?.item == nil }
    func outlineView(_ view: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat { rowHeight }
    func outlineView(_ view: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as? FolderTree.Node)?.item != nil }

    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FolderTree.Node else { return nil }
        let id = column?.identifier ?? NSUserInterfaceItemIdentifier("note")
        let cell = view.makeView(withIdentifier: id, owner: nil) as? ListCellView ?? ListCellView()
        cell.identifier = id
        cell.show(node, key: SortKey(rawValue: id.rawValue) ?? .name, look: look, preferences: preferences)
        cell.hidesName = id.rawValue == SortKey.name.rawValue && isRenamed(node)
        cell.isDropTarget = id.rawValue == SortKey.name.rawValue && isDropTarget(node)
        return cell
    }

    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { SkinnedRowView(look: look) }

    func outlineView(_ view: NSOutlineView, typeSelectStringFor column: NSTableColumn?, item: Any) -> String? {
        column?.identifier.rawValue == SortKey.name.rawValue ? (item as? FolderTree.Node)?.item?.name : nil
    }

    func outlineView(_ view: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        if !isSettingUp { onSort?(table.sort) }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) { if !isMatching { onSelectionChange?() } }

    // VoiceOver expands rows through the table itself.
    func outlineViewItemDidExpand(_ notification: Notification) { tableChanged(notification, expanded: true) }
    func outlineViewItemDidCollapse(_ notification: Notification) { tableChanged(notification, expanded: false) }
    private func tableChanged(_ notification: Notification, expanded: Bool) {
        guard !isMatching, let node = notification.userInfo?["NSObject"] as? FolderTree.Node, node.isExpanded != expanded else { return }
        if expanded { tree?.expand([node]) } else { tree?.collapse([node]) }
    }

    func outlineViewColumnDidResize(_ notification: Notification) {
        guard !isSettingUp else { return }
        redraw()
        onColumnsChange?()
    }
}

/// Where things go in the Name column, measured from each system. The triangles
/// stay in line at the left, however deep the item is.
@MainActor struct ListLayout {
    static let step: CGFloat = 24
    static let clickable: Range<CGFloat> = 0..<21
    let start: CGFloat
    let height: CGFloat
    private let list: ListMetrics

    init(depth: Int, height: CGFloat, in look: SkinAppearance) {
        list = look.skin.metrics.list
        start = CGFloat(depth) * Self.step
        self.height = height
    }

    private func middle(_ size: CGFloat) -> CGFloat { floor((height - list.rowLine - size) / 2) }
    var triangle: CGRect { CGRect(x: list.triangle, y: middle(12), width: 13, height: 12) }
    var icon: CGRect { CGRect(x: start + list.icon, y: middle(16), width: 16, height: 16) }
    var text: CGFloat { start + list.text }
}

/// Leaves drawing to the skin, and expanding to `FolderTree`.
final class ListOutlineView: NSOutlineView {
    var look: SkinAppearance?
    var contextMenu: (Bool) -> NSMenu? = { _ in nil }
    var willClick: () -> Void = {}
    var willType: () -> Void = {}
    var nameClicked: (Int) -> Void = { _ in }
    var drop: () -> DropHandler? = { nil }
    /// Set when the press being tracked turns into a drag of rows.
    var didDrag = false
    /// Replaced in tests, which AppKit's mouse tracking would end.
    var track: ((NSEvent) -> Void)?
    var onExpand: ((_ nodes: [FolderTree.Node], _ expand: Bool, _ deep: Bool) -> Void)?

    func node(at row: Int) -> FolderTree.Node? { row >= 0 && row < numberOfRows ? item(atRow: row) as? FolderTree.Node : nil }

    var sort: FolderSort {
        guard let d = sortDescriptors.first, let key = d.key.flatMap(SortKey.init) else { return FolderSort() }
        return FolderSort(key: key, ascending: d.ascending)
    }

    var sortedColumn: Range<CGFloat>? {
        let index = column(withIdentifier: NSUserInterfaceItemIdentifier(sort.key.rawValue))
        guard index >= 0, !tableColumns[index].isHidden else { return nil }
        let r = rect(ofColumn: index)
        return r.minX..<r.maxX
    }

    override func drawBackground(inClipRect clip: NSRect) {
        look?.skin.drawListBackground(in: clip, sorted: sortedColumn, rowLine: nil)
    }

    // The cell draws the triangle and the indent itself.
    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        guard column == 0, node(at: row)?.item != nil else { return super.frameOfCell(atColumn: column, row: row) }
        return rect(ofColumn: column).intersection(rect(ofRow: row))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        willClick()
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard node(at: row)?.item != nil else {
            deselectAll(nil)
            return contextMenu(false)
        }
        if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return contextMenu(true)
    }

    private var lastTyped = -TimeInterval.infinity
    /// The time of a click that also brought the window forward.
    private var firstClick: TimeInterval?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        firstClick = event?.timestamp
        return super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        willClick()
        let point = convert(event.locationInWindow, from: nil)
        if let node = node(at: row(at: point)), node.isExpandable, column(at: point) == 0,
           ListLayout.clickable.contains(point.x) {
            window?.makeFirstResponder(self)
            onExpand?([node], !node.isExpanded, event.modifierFlags.contains(.option))
        } else {
            didDrag = false
            let row = row(at: point), cell = nameCell(at: point)
            let isOnName = cell.map { $0.nameBox?.contains($0.convert(point, from: self)) ?? false } ?? false
            let wasChosen = event.isPlainClick && event.timestamp != firstClick && isOnName && selectedRowIndexes == [row]
            if let track { track(event) } else { super.mouseDown(with: event) }
            if wasChosen, !didDrag, !event.becameDrag(endingWith: NSApp.currentEvent) { nameClicked(row) }
        }
    }

    private func nameCell(at point: CGPoint) -> ListCellView? {
        let row = row(at: point), column = column(at: point)
        return row >= 0 && column == 0 ? view(atColumn: column, row: row, makeIfNecessary: false) as? ListCellView : nil
    }

    /// Whether this is on an item's icon or name. Dragging from anywhere else chooses rows.
    private func isOnItem(_ point: CGPoint) -> Bool {
        guard let cell = nameCell(at: point) else { return false }
        let place = cell.convert(point, from: self)
        return cell.iconBox?.contains(place) == true || cell.nameBox?.contains(place) == true
    }

    override func canDragRows(with rows: IndexSet, at point: NSPoint) -> Bool { isOnItem(point) }

    override func mouseDragged(with event: NSEvent) {
        willType()
        super.mouseDragged(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        willType()
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        willType()
        if event.isPlainReturn { return renameByKey() }
        // A space soon after a letter is part of a name being typed.
        if event.isPlainSpace, event.timestamp - lastTyped > 1 { return quickLookByKey() }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isSubset(of: .shift), event.specialKey == nil { lastTyped = event.timestamp }
        guard modifiers.isSubset(of: .option), let key = event.specialKey, key == .leftArrow || key == .rightArrow else { return super.keyDown(with: event) }
        let folders = selectedRowIndexes.compactMap { node(at: $0) }.filter(\.isExpandable)
        if !folders.isEmpty { onExpand?(folders, key == .rightArrow, modifiers == .option) }
    }

    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: any NSDraggingSource) -> NSDraggingSession {
        trim(items)
        return super.beginDraggingSession(with: items, event: event, source: source)
    }

    /// Leaves only the icon and name, so that empty space does not keep them away from the pointer.
    func trim(_ items: [NSDraggingItem]) {
        for item in items {
            let row = row(at: CGPoint(x: item.draggingFrame.midX, y: item.draggingFrame.midY))
            if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: true) as? ListCellView { item.show(cell, only: cell.contentBox, in: self) }
        }
    }

    // MARK: Drops

    private func item(under info: any NSDraggingInfo) -> FileItem? {
        let point = convert(info.draggingLocation, from: nil)
        return isOnItem(point) ? node(at: row(at: point))?.item : nil
    }

    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { drop()?.entered(info, over: item(under: info), in: self) ?? [] }
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { drop()?.updated(info, over: item(under: info), in: self) ?? [] }
    override func draggingExited(_ info: (any NSDraggingInfo)?) { drop()?.exited() }
    override func draggingEnded(_ info: any NSDraggingInfo) { drop()?.exited() }
    override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool { drop()?.perform(info, over: item(under: info)) ?? false }
    override func concludeDragOperation(_ info: (any NSDraggingInfo)?) {}
}

final class SkinnedRowView: NSTableRowView {
    private let look: SkinAppearance

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool { didSet { subviews.forEach { $0.needsDisplay = true } } }
    override func drawBackground(in dirtyRect: NSRect) {
        look.skin.drawListBackground(in: bounds, sorted: (superview as? ListOutlineView)?.sortedColumn, rowLine: bounds.maxY - 1)
    }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
    // The cell marks its icon and name instead.
    override func drawSelection(in dirtyRect: NSRect) {}
}

final class ListCellView: NSView {
    private static func formatter(_ set: (DateFormatter) -> Void) -> DateFormatter {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .none
        set(f)
        return f
    }
    private static let day = formatter { $0.setLocalizedDateFormatFromTemplate("EEEMMMdyyyy") }
    private static let time = formatter { $0.timeStyle = .short }
    private static let relativeDay = formatter {
        $0.dateStyle = .medium
        $0.doesRelativeDateFormatting = true
    }

    static func string(_ date: Date?, relative: Bool) -> String {
        guard let date else { return "—" }
        let isNear = Calendar.current.isDateInToday(date) || Calendar.current.isDateInYesterday(date) || Calendar.current.isDateInTomorrow(date)
        // Geneva has no narrow space, which macOS puts before AM and PM.
        return "\((relative && isNear ? relativeDay : day).string(from: date)), \(time.string(from: date))".replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private var node: FolderTree.Node?
    private var key = SortKey.name
    private var look: SkinAppearance?
    private var icon: NSImage?
    private var text = ""
    /// True while the name is being edited on top.
    var hidesName = false { didSet { if hidesName != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }

    func show(_ node: FolderTree.Node, key: SortKey, look: SkinAppearance, preferences: Preferences) {
        self.node = node
        self.key = key
        self.look = look
        icon = nil
        switch (node.item, key) {
        case (nil, _):
            text = switch node.note { case .failed(let message): message; default: "Loading…" }
        case (let item?, .name):
            text = preferences.name(of: item)
            icon = IconStore.shared.icon(for: item, size: 16, skin: look.skin) { [weak self] image in
                guard self?.node?.item?.url == item.url else { return }
                self?.icon = image
                self?.needsDisplay = true
            }
        case (let item?, .size): text = item.sizeToShow.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        case (let item?, .kind): text = item.kindDescription
        case (let item?, .modified): text = Self.string(item.modified, relative: preferences.usesRelativeDates)
        case (let item?, .created): text = Self.string(item.created, relative: preferences.usesRelativeDates)
        }
        toolTip = key == .name ? text : nil
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        needsDisplay = true
    }

    /// True while a drag is held over this folder.
    var isDropTarget = false { didSet { if isDropTarget != oldValue { needsDisplay = true } } }

    var iconBox: CGRect? {
        guard let look, let node, node.item != nil, key == .name else { return nil }
        return ListLayout(depth: node.depth, height: bounds.height, in: look).icon
    }
    var contentBox: CGRect? { if let iconBox, let nameBox { iconBox.union(nameBox).intersection(bounds).integral } else { nil } }
    /// The box around a selected item's name.
    var nameBox: CGRect? {
        guard let look, let node, node.item != nil, key == .name else { return nil }
        let font = look.font(.views), height = SkinText.lineHeight(font), area = textArea(node, look)
        let string = SkinText.attributed(text, font: font, color: look.skin.palette.text, slanted: node.item?.isAlias == true)
        return CGRect(x: area.minX - 1, y: floor((area.height - height) / 2), width: min(area.width, SkinText.width(string, font: font)) + 2, height: height)
    }

    private func textArea(_ node: FolderTree.Node, _ look: SkinAppearance) -> CGRect {
        let start = key == .name ? ListLayout(depth: node.depth, height: bounds.height, in: look).text : 6
        return CGRect(x: start, y: 0, width: max(0, bounds.width - start - 5), height: bounds.height - look.skin.metrics.list.rowLine)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let look, let node else { return }
        let selected = (superview as? NSTableRowView)?.isSelected == true || isDropTarget
        let p = look.skin.palette, font = look.font(.views), layout = ListLayout(depth: node.depth, height: bounds.height, in: look)
        if key == .name, node.isExpandable { look.skin.drawTriangle(in: layout.triangle, expanded: node.isExpanded) }
        icon?.drawIcon(in: layout.icon, selected: selected, dimmed: node.item?.isHidden == true, tint: Labels.color(node.item?.labelColor ?? 0))
        if hidesName { return }
        // As in Mac OS 9, a selected name is cut out of its box, showing the row.
        let isCut = selected && key == .name
        let row = (superview?.superview as? ListOutlineView)?.sort.key == .name ? p.listSorted : p.list
        let color = node.item == nil ? p.inactiveText : isCut ? row : p.text
        let string = SkinText.attributed(text, font: font, color: color, alignment: key == .size ? .right : .left,
                                         slanted: key == .name && node.item?.isAlias == true)
        if isCut, let nameBox {
            p.selection.setFill()
            nameBox.fill()
        }
        SkinText.drawLine(string, in: textArea(node, look), font: font)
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
        guard let table = tableView as? ListOutlineView else { return }
        let font = look.font(.views)
        var end: CGFloat = 0
        for (i, column) in table.tableColumns.enumerated() where !column.isHidden {
            let rect = headerRect(ofColumn: i), key = SortKey(rawValue: column.identifier.rawValue)
            look.skin.drawHeading(column.title, in: rect, sorted: key == table.sort.key, alignment: key == .size ? .right : .left,
                                  indent: key == .name ? look.skin.metrics.list.headingIndent : 7, font: font)
            end = max(end, rect.maxX)
        }
        if end < bounds.maxX {
            // Its right edge is out of sight, below the sort button's.
            look.skin.drawHeading("", in: CGRect(x: end, y: 0, width: bounds.maxX - end + 2, height: bounds.height), sorted: false, alignment: .left, indent: 0, font: font)
        }
    }
}

/// Keeps the title for accessibility. `SkinnedHeaderView` does the drawing.
final class SkinnedHeaderCell: NSTableHeaderCell {
    init(title: String, look: SkinAppearance) { super.init(textCell: title) }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
}

/// Reverses the order. It sits above the vertical scroll bar.
final class SortButtonView: NSView {
    var sort: () -> FolderSort = { FolderSort() }
    var onPress: (() -> Void)?
    private let look: SkinAppearance
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }

    init(look: SkinAppearance) {
        self.look = look
        super.init(frame: CGRect(x: 0, y: 0, width: look.skin.metrics.scrollerWidth, height: look.skin.metrics.headerHeight))
        setAccessibilityRole(.button)
        setAccessibilityLabel("Reverse Order")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    override func isAccessibilityElement() -> Bool { look.skin.hasSortButton }

    override func draw(_ dirtyRect: NSRect) { look.skin.drawSortButton(in: bounds, ascending: sort().ascending, pressed: isPressed) }

    override func mouseDown(with event: NSEvent) {
        guard look.skin.hasSortButton else { return }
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

    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}
