import Foundation

/// A folder whose subfolders can be expanded in place, to any depth.
///
/// Each expanded folder has a `FolderModel` that exists only while its contents
/// are showing. Which folders are expanded is remembered separately, so it
/// survives collapsing a parent, a lost server and switching views.
@MainActor
public final class FolderTree {
    /// Said in place of contents that are missing.
    public enum Note: Equatable, Sendable { case loading, failed(String) }

    public struct Row: Equatable, Sendable {
        public let depth: Int
        public let item: FileItem?
        public let note: Note?
        public let isExpanded: Bool
    }

    /// One line of the list. The same item keeps the same node through refreshes.
    @MainActor
    public final class Node {
        public let depth: Int
        public fileprivate(set) var item: FileItem?
        public fileprivate(set) var note: Note?
        public fileprivate(set) var isExpanded = false
        public var children: [Node] { noteNode.map { contents + [$0] } ?? contents }
        public var isExpandable: Bool { item.map { $0.kind == .folder && !$0.isAlias } ?? false }

        /// The names leading here from the top folder, joined by slashes.
        fileprivate let key: String
        fileprivate var contents: [Node] = []
        fileprivate var noteNode: Node?
        fileprivate var model: FolderModel?
        fileprivate var isWaiting = false
        fileprivate var holdsTurn = false
        fileprivate var isSlow = false

        fileprivate init(key: String, depth: Int, item: FileItem? = nil, note: Note? = nil) {
            self.key = key
            self.depth = depth
            self.item = item
            self.note = note
        }

        fileprivate func setNote(_ new: Note?) {
            if new == nil { noteNode = nil } else if let noteNode { noteNode.note = new } else { noteNode = Node(key: "", depth: depth + 1, note: new) }
        }
    }

    public let root: FolderModel
    public private(set) var topNodes: [Node] = []
    public var onChange: (() -> Void)?
    /// Called when expanding everything inside a folder stops early.
    public var onDeepLimit: (() -> Void)?

    /// Expanded folders are only read and watched while this is true.
    public var showsExpanded = true {
        didSet {
            guard showsExpanded != oldValue else { return }
            topNodes.forEach(close)
            if showsExpanded { reopen(topNodes) }
        }
    }

    public var showsHidden: Bool {
        get { loader.showHidden }
        set {
            guard newValue != loader.showHidden else { return }
            loader.showHidden = newValue
            root.loader = loader
            for node in open.values { node.model?.loader = loader }
            if root.isStarted { reload() }
        }
    }

    public var sortOrder: FolderSort {
        get { root.sortOrder }
        set {
            guard newValue != root.sortOrder else { return }
            isSorting = true
            root.sortOrder = newValue
            for node in open.values { node.model?.sortOrder = newValue }
            isSorting = false
            onChange?()
        }
    }

    /// Whether to work out how much each folder holds. Never done on servers.
    public var sizesFolders = false {
        didSet {
            guard sizesFolders != oldValue else { return }
            measure()
            if !sizesFolders { sizesChanged() }
        }
    }
    private let sizer: FolderSizer

    private var loader: DirectoryLoader
    private let deepLimit: Int
    private var remembered: Set<String>
    /// Folders still loading whose own subfolders should open when they finish.
    private var deep: Set<String> = []
    private var open: [String: Node] = [:]
    private var isSorting = false

    /// Loads nobody asked for by hand take turns, so that they cannot flood a server.
    private var waiting: [Node] = []
    private var turnsTaken = 0
    private static let turns = 4

    private var lastNotice = ContinuousClock.now - .seconds(1)
    private var noticeIsDue = false

    /// `expanded` is an earlier `expandedFolders`.
    public init(root: FolderModel, expanded: [String] = [], loader: DirectoryLoader = DirectoryLoader(), deepLimit: Int = 2000) {
        self.root = root
        self.loader = loader
        self.deepLimit = deepLimit
        remembered = Set(expanded)
        sizer = FolderSizer(loader: loader)
        sizer.onSizes = { [weak self] in self?.sizesChanged() }
        connect(root)
        root.onChange = { [weak self] in self?.rootChanged() }
        root.onChangeBelow = { [weak self] in self?.diskChanged($0, under: "") }
    }

    // MARK: Reading the tree

    public var expandedFolders: [String] { remembered.sorted() }
    public var isBusy: Bool { root.isBusy || !waiting.isEmpty || open.values.contains { $0.model?.isBusy == true } }

    public var visibleNodes: [Node] {
        var all: [Node] = []
        func add(_ node: Node) {
            all.append(node)
            node.children.forEach(add)
        }
        topNodes.forEach(add)
        return all
    }

    public var rows: [Row] { visibleNodes.map { Row(depth: $0.depth, item: $0.item, note: $0.note, isExpanded: $0.isExpanded) } }

    /// The visible items at these places, in the order they are listed.
    public func items(at urls: Set<URL>) -> [FileItem] {
        visibleNodes.compactMap(\.item).filter { urls.contains($0.url) }
    }

    /// The same by path, for URLs that did not come from here. Those can differ
    /// in a final slash.
    public func items(atPaths paths: Set<String>) -> [FileItem] {
        visibleNodes.compactMap(\.item).filter { paths.contains($0.url.standardizedFileURL.path) }
    }

    // MARK: Loading

    public func start() { root.start() }

    public func stop() {
        root.stop()
        topNodes.forEach(close)
        deep = []
        sizer.want([])
    }

    public func reload() {
        root.reload()
        diskChanged(nil, under: "")
    }

    /// Reads everything again because someone asked, without waiting for what is stuck.
    public func retry() {
        root.retry()
        for node in open.values { if node.model?.isDisconnected == true { node.model?.retry() } else { wait(node) } }
    }

    /// Reads these folders again if they are showing. Servers may not report
    /// even our own changes.
    public func refresh(_ folders: Set<String>) {
        if folders.contains(root.url.standardizedFileURL.path) { root.reload() }
        for node in open.values {
            if let model = node.model, folders.contains(model.url.standardizedFileURL.path) { model.reload() }
        }
    }

    /// Keeps a folder expanded after it is renamed or moved within this one.
    /// Call after the change, before the new name has been read.
    public func relocate(_ old: URL, to new: URL) {
        guard let from = key(for: old), let to = key(for: new) else { return }
        remembered = Set(remembered.map { $0 == from || $0.hasPrefix(from + "/") ? to + $0.dropFirst(from.count) : $0 })
        // An older reading would lack the new name, and so forget it.
        let parent = to.lastIndex(of: "/").map { String(to[..<$0]) }
        (parent == nil ? root : parent.flatMap { open[$0]?.model })?.restartReading()
    }

    private func key(for url: URL) -> String? {
        let top = root.url.standardizedFileURL.path, inside = top.hasSuffix("/") ? top : top + "/", path = url.standardizedFileURL.path
        return path.hasPrefix(inside) ? String(path.dropFirst(inside.count)) : nil
    }

    /// Call when the window becomes active. Servers may not report changes.
    public func refreshIfRemote() {
        if root.isRemote { return reload() }
        for (key, node) in open where node.model?.isRemote == true {
            node.model?.reload()
            diskChanged(nil, under: key + "/")
        }
    }

    // MARK: Expanding

    /// `deep` also expands everything inside.
    public func expand(_ nodes: [Node], deep isDeep: Bool = false) {
        for node in nodes where node.isExpandable {
            remembered.insert(node.key)
            if !node.isExpanded { open(node, now: true) }
            if isDeep { expandInside(node) }
        }
        tell()
    }

    /// `deep` also forgets which folders inside were expanded.
    public func collapse(_ nodes: [Node], deep isDeep: Bool = false) {
        for node in nodes where node.isExpandable {
            let inside = node.key + "/"
            remembered.remove(node.key)
            if isDeep { remembered = remembered.filter { !$0.hasPrefix(inside) } }
            deep = deep.filter { $0 != node.key && !$0.hasPrefix(inside) }
            close(node)
        }
        tell()
    }

    private func expandInside(_ node: Node) {
        guard let model = node.model else { return }
        guard model.phase == .loaded else { deep.insert(node.key); return }
        for child in node.contents where child.isExpandable {
            if !remembered.contains(child.key) {
                guard remembered.count < deepLimit else {
                    deep = []
                    onDeepLimit?()
                    return
                }
                remembered.insert(child.key)
            }
            if !child.isExpanded { open(child, now: false) }
            expandInside(child)
        }
    }

    private func reopen(_ nodes: [Node]) {
        guard showsExpanded, !remembered.isEmpty else { return }
        for node in nodes where node.isExpandable && !node.isExpanded && remembered.contains(node.key) { open(node, now: false) }
    }

    private func open(_ node: Node, now: Bool) {
        guard let item = node.item else { return }
        let model = FolderModel(url: item.url, sortOrder: root.sortOrder, loader: loader)
        model.onChange = { [weak self, weak node] in if let node { self?.contentsChanged(node) } }
        connect(model)
        model.onIdle = { [weak self, weak node] in if let node { self?.endTurn(node) } }
        let inside = node.key + "/"
        model.onChangeBelow = { [weak self] in self?.diskChanged($0, under: inside) }
        node.model = model
        node.isExpanded = true
        open[node.key] = node
        if now { load(node) } else { wait(node) }
        Task { [weak self, weak node, weak model] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, let node, let model, node.model === model, model.phase == .loading else { return }
            node.isSlow = true
            contentsChanged(node)
        }
    }

    private func close(_ node: Node) {
        guard node.isExpanded else { return }
        node.model?.stop()
        node.model = nil
        node.isExpanded = false
        node.isSlow = false
        open[node.key] = nil
        node.contents.forEach(close)
        node.contents = []
        node.setNote(nil)
        if node.isWaiting {
            node.isWaiting = false
            waiting.removeAll { $0 === node }
        }
        endTurn(node)
    }

    // MARK: Taking turns

    private func load(_ node: Node) {
        // One watcher covers everything on a disk, since macOS limits how many
        // there can be. Another disk needs its own.
        if node.model?.isStarted == true { node.model?.reload() } else { node.model?.start(watching: node.item?.isVolume == true) }
    }

    private func wait(_ node: Node) {
        guard !node.isWaiting else { return }
        node.isWaiting = true
        waiting.append(node)
        takeTurns()
    }

    private func takeTurns() {
        while turnsTaken < Self.turns, !waiting.isEmpty {
            let node = waiting.removeFirst()
            node.isWaiting = false
            if !node.holdsTurn {
                node.holdsTurn = true
                turnsTaken += 1
            }
            load(node)
        }
    }

    private func endTurn(_ node: Node) {
        guard node.holdsTurn else { return }
        node.holdsTurn = false
        turnsTaken -= 1
        takeTurns()
    }

    // MARK: Folder sizes

    private func connect(_ model: FolderModel) {
        model.folderSize = { [weak self] in self?.sizer.size(of: $0) }
        model.onStir = { [weak self, url = model.url] in self?.sizer.contentsChanged($0, in: url) }
    }

    /// Asks for the sizes of the folders that are showing, or for none.
    private func measure() {
        var urls: [URL] = []
        func add(_ nodes: [Node], from model: FolderModel) {
            let isServer = model.server != nil || model.isRemote
            for node in nodes {
                if !isServer, let item = node.item, item.needsMeasuring { urls.append(item.url) }
                if let inside = node.model { add(node.contents, from: inside) }
            }
        }
        if sizesFolders, root.isStarted { add(topNodes, from: root) }
        sizer.want(urls)
    }

    private func sizesChanged() {
        root.sizesChanged()
        for node in open.values { node.model?.sizesChanged() }
    }

    /// Says that the rows changed, which may have brought new folders.
    private func tell() {
        measure()
        onChange?()
    }

    // MARK: Changes

    /// `changed` holds paths from the watched folder, or is nil for everything in it.
    private func diskChanged(_ changed: Set<String>?, under prefix: String) {
        guard let changed else {
            for (key, node) in open where key.hasPrefix(prefix) { wait(node) }
            return
        }
        for path in changed where !path.isEmpty { open[prefix + path]?.model?.reload() }
    }

    private func rootChanged() {
        topNodes = update(topNodes, with: root.items, in: root.url, prefix: "", depth: 0, isComplete: root.phase == .loaded && !root.isOutdated)
        notify()
    }

    private func contentsChanged(_ node: Node) {
        guard let model = node.model else { return }
        node.contents = update(node.contents, with: model.items, in: model.url, prefix: node.key + "/", depth: node.depth + 1, isComplete: model.phase == .loaded && !model.isOutdated)
        switch model.phase {
        case .loaded: node.setNote(nil)
        case .failed(let message, _), .disconnected(let message, _): node.setNote(.failed(message))
        // Trying again keeps the last failure in view until there is news.
        case .loading: if node.isSlow, node.noteNode == nil { node.setNote(.loading) }
        }
        if model.phase == .loaded, deep.remove(node.key) != nil { expandInside(node) }
        notify()
    }

    private func update(_ old: [Node], with items: [FileItem], in folder: URL, prefix: String, depth: Int, isComplete: Bool) -> [Node] {
        var known = Dictionary(old.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let isTrash = loader.trash.isTrash(folder), folderPath = folder.standardizedFileURL.path
        let new = items.map { item in
            // The startup disk's path has no name in it.
            var key = prefix + (item.url.path == "/" ? item.name : item.url.lastPathComponent)
            // Another disk may have the same name in the Trash. No name contains ":".
            if isTrash {
                let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
                if parent != folderPath { key += parent.replacingOccurrences(of: "/", with: ":") }
            }
            guard let node = known.removeValue(forKey: key) else { return Node(key: key, depth: depth, item: item) }
            node.item = item
            if !node.isExpandable { close(node) }
            return node
        }
        known.values.forEach(close)
        // Only a complete reading, newer than any rename, shows that a folder is really gone.
        if isComplete, !remembered.isEmpty {
            let folders = Set(new.lazy.filter(\.isExpandable).map(\.key))
            remembered = remembered.filter { key in
                guard key.hasPrefix(prefix) else { return true }
                return folders.contains(prefix + key.dropFirst(prefix.count).prefix { $0 != "/" })
            }
        }
        reopen(new)
        return new
    }

    /// Many folders can finish at once, so notices are at least a moment apart.
    private func notify() {
        guard !isSorting, !noticeIsDue else { return }
        let gap = Duration.milliseconds(100), since = ContinuousClock.now - lastNotice
        if since >= gap {
            lastNotice = .now
            tell()
        } else {
            noticeIsDue = true
            Task { [weak self] in
                try? await Task.sleep(for: gap - since)
                guard let self else { return }
                noticeIsDue = false
                lastNotice = .now
                tell()
            }
        }
    }
}
