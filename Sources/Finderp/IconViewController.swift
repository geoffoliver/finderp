import AppKit
import FinderpCore
import FinderpSkin

final class IconViewController: NSViewController, FolderContent, NSCollectionViewDataSource, NSCollectionViewDelegate {
    var onOpen: (([FileItem]) -> Void)?
    var onSelectionChange: (() -> Void)?
    var contextMenu: ((Bool) -> NSMenu)?
    let renamer: Renamer

    private let look: SkinAppearance
    private let preferences: Preferences
    private let collection = IconCollectionView()
    private let grid = IconGridLayout()
    private var items: [FileItem] = []

    init(look: SkinAppearance, preferences: Preferences) {
        self.look = look
        self.preferences = preferences
        renamer = Renamer(look: look)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        collection.collectionViewLayout = grid
        collection.dataSource = self
        collection.delegate = self
        collection.registerForDraggedTypes(DropHandler.types)
        for isLocal in [true, false] { collection.setDraggingSourceOperationMask(.offered, forLocal: isLocal) }
        collection.drop = { [weak self] in self?.drop }
        collection.itemAt = { [weak self] in if let self, items.indices.contains($0) { items[$0] } else { nil } }
        collection.selectionChanged = { [weak self] in self?.onSelectionChange?() }
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [look.skin.palette.content]
        collection.register(IconCell.self, forItemWithIdentifier: IconCell.identifier)
        collection.names = { [weak self] in self?.items.map(\.name) ?? [] }
        collection.open = { [weak self] in
            guard let self else { return }
            onOpen?(collection.selectionIndexPaths.map(\.item).sorted().map { items[$0] })
        }
        collection.contextMenu = { [weak self] in self?.contextMenu?($0) }
        collection.willClick = { [weak self] in self?.renamer.end(commit: true) }
        collection.willType = { [weak self] in self?.renamer.cancelClick() }
        // The folder may have changed while the button was down.
        collection.nameClicked = { [weak self] in if let self, items.indices.contains($0) { renamer.nameClicked(items[$0].url) } }
        renamer.onChange = { [weak self] in self?.markRenamed() }
        grid.cell = cellSize
        view = SkinnedScrollView(document: collection, look: look)
    }

    /// Spacing measured from Mac OS 9, stretched for larger fonts.
    private var cellSize: CGSize {
        let size = preferences.iconSize
        return CGSize(width: size + (preferences.gridSpacing == .wide ? 96 : 64), height: max(size + 32, size + 19 + SkinText.lineHeight(look.font(.views))))
    }

    var focusView: NSView { collection }

    var idealSize: CGSize {
        let bar = look.skin.metrics.scrollerWidth, columns = min(5, max(1, items.count))
        let g = IconGrid(cell: grid.cell, inset: grid.inset, width: CGFloat(columns) * grid.cell.width + 2 * grid.inset, count: items.count)
        return CGSize(width: g.contentSize.width + bar, height: g.contentSize.height + bar)
    }

    var selectedURLs: Set<URL> {
        get { Set(collection.selectionIndexPaths.map { items[$0.item].url }) }
        set { collection.selectionIndexPaths = Set(items.indices.filter { newValue.contains(items[$0].url) }.map { IndexPath(item: $0, section: 0) }) }
    }

    func scrollToSelection() {
        let frames = collection.selectionIndexPaths.sorted().compactMap { grid.layoutAttributesForItem(at: $0)?.frame }
        if let first = frames.first { collection.scrollToVisible(first) }
    }

    // Clicks do not go through the collection's own property.
    func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { onSelectionChange?() }
    func collectionView(_ view: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { onSelectionChange?() }

    // MARK: Dragging

    var drop: DropHandler?
    var onTrash: (([URL]) -> Void)?
    var dropTarget: URL? { didSet { if dropTarget != oldValue { markDropTarget() } } }
    private var dragged: [URL] = []

    func dragBegan(_ urls: [URL]) {
        dragged = urls
        collection.didDrag = true
        renamer.cancelClick()
    }

    func dragEnded(_ operation: NSDragOperation) {
        let urls = dragged
        dragged = []
        if operation == .delete, !urls.isEmpty { onTrash?(urls) }
    }

    private func markDropTarget() {
        for case let cell as IconCell in collection.visibleItems() {
            if let path = collection.indexPath(for: cell), path.item < items.count { cell.isDropTarget = items[path.item].url == dropTarget }
        }
    }

    func collectionView(_ view: NSCollectionView, canDragItemsAt paths: Set<IndexPath>, with event: NSEvent) -> Bool { true }
    func collectionView(_ view: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> (any NSPasteboardWriting)? {
        items.indices.contains(path.item) ? items[path.item].url as NSURL : nil
    }
    func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forItemsAt paths: Set<IndexPath>) {
        dragBegan(paths.map(\.item).sorted().filter(items.indices.contains).map { items[$0].url })
    }
    func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, dragOperation operation: NSDragOperation) {
        dragEnded(operation)
    }

    // MARK: Renaming

    func beginRenaming(_ url: URL, typed: String?) {
        collection.layoutSubtreeIfNeeded()
        if let place = namePlace(url) { renamer.begin(url, typed: typed, in: collection, centered: true, place: place) }
    }

    private func namePlace(_ url: URL) -> CGRect? {
        guard let index = items.firstIndex(where: { $0.url == url }) else { return nil }
        let cell = grid.grid.frame(at: index)
        return CGRect(x: cell.minX, y: IconCellView.iconRect(preferences.iconSize, in: cell).maxY, width: cell.width, height: SkinText.lineHeight(look.font(.views)))
    }

    private func repositionRenaming() {
        guard let url = renamer.url else { return }
        collection.layoutSubtreeIfNeeded()
        renamer.reposition(namePlace(url))
    }

    private func markRenamed() {
        for case let cell as IconCell in collection.visibleItems() {
            if let path = collection.indexPath(for: cell), path.item < items.count { cell.hidesName = items[path.item].url == renamer.url }
        }
    }

    func iconFrame(for url: URL) -> CGRect? {
        guard let index = items.firstIndex(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }),
              let cell = grid.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return nil }
        return collection.onScreen(IconCellView.iconRect(preferences.iconSize, in: cell))
    }

    func show(_ tree: FolderTree) {
        _ = view
        let new = tree.root.items
        guard new != items else { return }
        let selection = selectedURLs
        items = new
        collection.reloadData()
        selectedURLs = selection
        repositionRenaming()
    }

    func appearanceChanged() {
        grid.cell = cellSize
        grid.invalidateLayout()
        let selection = selectedURLs
        collection.reloadData()
        selectedURLs = selection
        repositionRenaming()
    }

    func openFoldersChanged() {
        for case let cell as IconCell in collection.visibleItems() {
            if let path = collection.indexPath(for: cell) { cell.show(items[path.item], look: look, preferences: preferences) }
        }
    }

    func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let cell = view.makeItem(withIdentifier: IconCell.identifier, for: path)
        (cell as? IconCell)?.show(items[path.item], look: look, preferences: preferences)
        (cell as? IconCell)?.hidesName = items[path.item].url == renamer.url
        (cell as? IconCell)?.isDropTarget = items[path.item].url == dropTarget
        return cell
    }
}

/// Adds opening, arrow keys and type-to-select.
final class IconCollectionView: NSCollectionView {
    var names: () -> [String] = { [] }
    var open: () -> Void = {}
    var contextMenu: (Bool) -> NSMenu? = { _ in nil }
    var willClick: () -> Void = {}
    var willType: () -> Void = {}
    var nameClicked: (Int) -> Void = { _ in }
    var drop: () -> DropHandler? = { nil }
    var itemAt: (Int) -> FileItem? = { _ in nil }
    /// Set when the press being tracked turns into a drag of items.
    var didDrag = false
    /// Replaced in tests, which AppKit's mouse tracking would end.
    var track: ((NSEvent) -> Void)?
    var selectionChanged: () -> Void = {}
    override var selectionIndexPaths: Set<IndexPath> { didSet { if selectionIndexPaths != oldValue { selectionChanged() } } }
    private var typeSelect = TypeSelect()
    private var lastTyped = -TimeInterval.infinity
    private var lead: Int?

    override func menu(for event: NSEvent) -> NSMenu? {
        willClick()
        window?.makeFirstResponder(self)
        guard let path = path(at: convert(event.locationInWindow, from: nil)) else {
            selectionIndexPaths = []
            return contextMenu(false)
        }
        if !selectionIndexPaths.contains(path) {
            selectionIndexPaths = [path]
            lead = path.item
        }
        return contextMenu(true)
    }

    /// Only an icon or its name counts, as for other clicks.
    private func path(at point: CGPoint) -> IndexPath? {
        let hit = hitTest(superview?.convert(point, from: self) ?? point)
        return hit === self || hit == nil ? nil : indexPathForItem(at: point)
    }

    override func mouseDown(with event: NSEvent) {
        didDrag = false
        willClick()
        let point = convert(event.locationInWindow, from: nil), clicked = indexPathForItem(at: point)
        let isOnName = clicked.flatMap { item(at: $0) as? IconCell }?.isName(at: point, in: self) ?? false
        let wasChosen = event.isPlainClick && isOnName && selectionIndexPaths == clicked.map { [$0] }
        if let track { track(event) } else { super.mouseDown(with: event) }
        if didDrag { return }
        if wasChosen, let clicked, !event.becameDrag(endingWith: NSApp.currentEvent) { nameClicked(clicked.item) }
        let path = indexPathForItem(at: point)
        lead = path?.item
        if event.clickCount == 2, let path, selectionIndexPaths.contains(path) { open() }
    }

    override func moveUp(_ sender: Any?) { move(.up) }
    override func moveDown(_ sender: Any?) { move(.down) }
    override func moveLeft(_ sender: Any?) { move(.left) }
    override func moveRight(_ sender: Any?) { move(.right) }
    override func moveUpAndModifySelection(_ sender: Any?) { move(.up, extend: true) }
    override func moveDownAndModifySelection(_ sender: Any?) { move(.down, extend: true) }
    override func moveLeftAndModifySelection(_ sender: Any?) { move(.left, extend: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(.right, extend: true) }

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
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers.isEmpty, let text = event.characters, let scalar = text.unicodeScalars.first,
           scalar.value >= 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) {
            lastTyped = event.timestamp
            if let index = typeSelect.type(text, at: event.timestamp, names: names()) { select(index, extend: false) }
        } else {
            interpretKeyEvents([event])
        }
    }

    private func move(_ direction: IconGrid.Direction, extend: Bool = false) {
        guard let grid = (collectionViewLayout as? IconGridLayout)?.grid else { return }
        let selected = selectionIndexPaths.map(\.item)
        let from = lead.flatMap { selected.contains($0) ? $0 : nil } ?? selected.min()
        if let next = grid.move(from: from, direction) { select(next, extend: extend) }
    }

    private func select(_ index: Int, extend: Bool) {
        lead = index
        let path = IndexPath(item: index, section: 0)
        selectionIndexPaths = extend ? selectionIndexPaths.union([path]) : [path]
        if let frame = collectionViewLayout?.layoutAttributesForItem(at: path)?.frame { scrollToVisible(frame) }
    }

    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: any NSDraggingSource) -> NSDraggingSession {
        trim(items)
        return super.beginDraggingSession(with: items, event: event, source: source)
    }

    /// Leaves only the icon and name, so that empty space does not keep them away from the pointer.
    func trim(_ items: [NSDraggingItem]) {
        for item in items {
            let middle = CGPoint(x: item.draggingFrame.midX, y: item.draggingFrame.midY)
            if let face = indexPathForItem(at: middle).flatMap({ self.item(at: $0) })?.view as? IconCellView { item.show(face, only: face.contentBox, in: self) }
        }
    }

    // MARK: Drops

    private func item(under info: any NSDraggingInfo) -> FileItem? { path(at: convert(info.draggingLocation, from: nil)).flatMap { itemAt($0.item) } }

    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { drop()?.entered(info, over: item(under: info), in: self) ?? [] }
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { drop()?.updated(info, over: item(under: info), in: self) ?? [] }
    override func draggingExited(_ info: (any NSDraggingInfo)?) { drop()?.exited() }
    override func draggingEnded(_ info: any NSDraggingInfo) { drop()?.exited() }
    override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool { drop()?.perform(info, over: item(under: info)) ?? false }
    override func concludeDragOperation(_ info: (any NSDraggingInfo)?) {}
}

final class IconGridLayout: NSCollectionViewLayout {
    var cell = CGSize(width: 128, height: 64)
    let inset: CGFloat = 0
    private(set) var grid = IconGrid(cell: CGSize(width: 128, height: 64), inset: 0, width: 100, count: 0)

    override func prepare() {
        guard let collectionView else { return }
        let width = collectionView.enclosingScrollView?.contentSize.width ?? collectionView.bounds.width
        let count = collectionView.numberOfSections > 0 ? collectionView.numberOfItems(inSection: 0) : 0
        grid = IconGrid(cell: cell, inset: inset, width: width, count: count)
    }

    override var collectionViewContentSize: NSSize { grid.contentSize }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        grid.indices(in: rect).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
    }

    override func layoutAttributesForItem(at path: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard path.item < grid.count else { return nil }
        let a = NSCollectionViewLayoutAttributes(forItemWith: path)
        a.frame = grid.frame(at: path.item)
        return a
    }

    override func shouldInvalidateLayout(forBoundsChange new: NSRect) -> Bool { new.width != grid.width }
}

final class IconCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("IconCell")
    private var face: IconCellView? { view as? IconCellView }

    override func loadView() { view = IconCellView() }

    var hidesName: Bool {
        get { face?.hidesName ?? false }
        set { face?.hidesName = newValue }
    }

    var isDropTarget: Bool {
        get { face?.isDropTarget ?? false }
        set { face?.isDropTarget = newValue }
    }

    func show(_ item: FileItem, look: SkinAppearance, preferences: Preferences) { face?.show(item, look: look, preferences: preferences) }

    func isName(at point: CGPoint, in view: NSView) -> Bool { face.map { $0.isName(at: $0.convert(point, from: view)) } ?? false }

    override var isSelected: Bool { didSet { updateHighlight() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateHighlight() } }

    /// Previews the result while a selection rectangle is being dragged.
    private func updateHighlight() {
        face?.isSelected = switch highlightState {
        case .forSelection: true
        case .forDeselection: false
        default: isSelected
        }
    }
}

final class IconCellView: NSView {
    private var item: FileItem?
    private var look: SkinAppearance?
    private var icon: NSImage?
    private var iconSize: CGFloat = 32
    private var name = ""
    /// True while the name is being edited on top.
    var hidesName = false { didSet { if hidesName != oldValue { needsDisplay = true } } }
    /// True while a drag is held over this folder.
    var isDropTarget = false { didSet { if isDropTarget != oldValue { needsDisplay = true } } }
    private var isMarked: Bool { isSelected || isDropTarget }
    var isSelected = false {
        didSet {
            if isSelected != oldValue { needsDisplay = true }
            setAccessibilitySelected(isSelected)
        }
    }

    override var isFlipped: Bool { true }

    func show(_ item: FileItem, look: SkinAppearance, preferences: Preferences) {
        self.item = item
        self.look = look
        iconSize = preferences.iconSize
        name = preferences.name(of: item)
        icon = IconStore.shared.icon(for: item, size: iconSize, skin: look.skin) { [weak self] image in
            guard self?.item?.url == item.url else { return }
            self?.icon = image
            self?.needsDisplay = true
        }
        toolTip = name
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(name)
        needsDisplay = true
    }

    /// Where the icon goes in its space in the grid. The name is just below.
    static func iconRect(_ size: CGFloat, in cell: CGRect) -> CGRect { CGRect(x: floor(cell.midX) - size / 2, y: cell.minY + 4, width: size, height: size) }
    private var iconRect: CGRect { Self.iconRect(iconSize, in: bounds) }

    private func label(_ item: FileItem, _ look: SkinAppearance) -> (text: NSAttributedString, rect: CGRect) {
        let p = look.skin.palette, font = look.font(.views)
        let text = SkinText.attributed(name, font: font, color: isMarked ? p.selectedText : p.text, alignment: .center, slanted: item.isAlias)
        let width = min(bounds.width - 4, SkinText.width(text, font: font) + 4)
        return (text, CGRect(x: floor(bounds.midX - width / 2), y: iconRect.maxY, width: width, height: SkinText.lineHeight(font)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item, let look else { return }
        icon?.drawIcon(in: iconRect, selected: isMarked, dimmed: item.isHidden, tint: Labels.color(item.labelColor))
        if hidesName { return }
        let (text, rect) = label(item, look)
        if isMarked {
            look.skin.palette.selection.setFill()
            rect.fill()
        }
        SkinText.drawLine(text, in: rect.insetBy(dx: 2, dy: 0), font: look.font(.views))
    }

    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }

    /// The icon and its name, without the space around them.
    var contentBox: CGRect? { if let item, let look { iconRect.union(label(item, look).rect).integral } else { nil } }

    func isName(at point: CGPoint) -> Bool {
        if let item, let look { label(item, look).rect.contains(point) } else { false }
    }

    /// Only the icon and its name can be clicked. The gaps start a selection rectangle.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let item, let look, let superview else { return nil }
        let p = convert(point, from: superview)
        return iconRect.contains(p) || label(item, look).rect.contains(p) ? self : nil
    }
}
