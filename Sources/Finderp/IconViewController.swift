import AppKit
import FinderpCore
import FinderpSkin

final class IconViewController: NSViewController, FolderContent, NSCollectionViewDataSource {
    var onOpen: (([FileItem]) -> Void)?

    private let look: SkinAppearance
    private let preferences: Preferences
    private let collection = IconCollectionView()
    private let grid = IconGridLayout()
    private var items: [FileItem] = []

    init(look: SkinAppearance, preferences: Preferences) {
        self.look = look
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        collection.collectionViewLayout = grid
        collection.dataSource = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [look.skin.palette.content]
        collection.register(IconCell.self, forItemWithIdentifier: IconCell.identifier)
        collection.names = { [weak self] in self?.items.map(\.name) ?? [] }
        collection.open = { [weak self] in
            guard let self else { return }
            onOpen?(collection.selectionIndexPaths.map(\.item).sorted().map { items[$0] })
        }
        grid.cell = cellSize
        view = SkinnedScrollView(document: collection, look: look)
    }

    /// Spacing measured from Mac OS 9, stretched for larger fonts.
    private var cellSize: CGSize { CGSize(width: preferences.gridSpacing == .wide ? 128 : 96, height: max(64, 51 + SkinText.lineHeight(look.font(.views)))) }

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

    func iconFrame(for url: URL) -> CGRect? {
        guard let index = items.firstIndex(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }),
              let cell = grid.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return nil }
        return collection.onScreen(CGRect(x: floor(cell.midX) - 16, y: cell.minY + 4, width: 32, height: 32))
    }

    func show(_ tree: FolderTree) {
        _ = view
        let new = tree.root.items
        guard new != items else { return }
        let selection = selectedURLs
        items = new
        collection.reloadData()
        selectedURLs = selection
    }

    func appearanceChanged() {
        grid.cell = cellSize
        grid.invalidateLayout()
        let selection = selectedURLs
        collection.reloadData()
        selectedURLs = selection
    }

    func openFoldersChanged() {
        for case let cell as IconCell in collection.visibleItems() {
            if let path = collection.indexPath(for: cell) { cell.show(items[path.item], look: look) }
        }
    }

    func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let cell = view.makeItem(withIdentifier: IconCell.identifier, for: path)
        (cell as? IconCell)?.show(items[path.item], look: look)
        return cell
    }
}

/// Adds opening, arrow keys and type-to-select.
final class IconCollectionView: NSCollectionView {
    var names: () -> [String] = { [] }
    var open: () -> Void = {}
    private var typeSelect = TypeSelect()
    private var lead: Int?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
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

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers.isEmpty, let text = event.characters, let scalar = text.unicodeScalars.first,
           scalar.value > 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) {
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

    func show(_ item: FileItem, look: SkinAppearance) { face?.show(item, look: look) }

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
    var isSelected = false {
        didSet {
            if isSelected != oldValue { needsDisplay = true }
            setAccessibilitySelected(isSelected)
        }
    }

    override var isFlipped: Bool { true }

    func show(_ item: FileItem, look: SkinAppearance) {
        self.item = item
        self.look = look
        icon = IconStore.shared.icon(for: item, size: 32, skin: look.skin) { [weak self] image in
            guard self?.item?.url == item.url else { return }
            self?.icon = image
            self?.needsDisplay = true
        }
        toolTip = item.name
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(item.name)
        needsDisplay = true
    }

    private var iconRect: CGRect { CGRect(x: floor(bounds.midX) - 16, y: 4, width: 32, height: 32) }

    private func label(_ item: FileItem, _ look: SkinAppearance) -> (text: NSAttributedString, rect: CGRect) {
        let p = look.skin.palette, font = look.font(.views)
        let text = SkinText.attributed(item.name, font: font, color: isSelected ? p.selectedText : p.text, alignment: .center, slanted: item.isAlias)
        let width = min(bounds.width - 4, SkinText.width(text, font: font) + 4)
        return (text, CGRect(x: floor(bounds.midX - width / 2), y: iconRect.maxY, width: width, height: SkinText.lineHeight(font)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item, let look else { return }
        icon?.drawIcon(in: iconRect, selected: isSelected)
        let (text, rect) = label(item, look)
        if isSelected {
            look.skin.palette.selection.setFill()
            rect.fill()
        }
        SkinText.drawLine(text, in: rect.insetBy(dx: 2, dy: 0), font: look.font(.views))
    }

    /// Only the icon and its name can be clicked. The gaps start a selection rectangle.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let item, let look, let superview else { return nil }
        let p = convert(point, from: superview)
        return iconRect.contains(p) || label(item, look).rect.contains(p) ? self : nil
    }
}
