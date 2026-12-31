import Foundation

/// One search and what it has found so far, in order.
@MainActor
public final class FolderSearch {
    public enum Phase: Equatable, Sendable {
        case idle, looking, finished, stopped
        /// There were more than anyone would read.
        case full
        case failed(String)
    }

    public private(set) var items: [FileItem] = []
    public private(set) var phase = Phase.idle
    /// Whether some folders could not be read.
    public private(set) var skippedFolders = false
    public var onChange: (() -> Void)?
    public var sortOrder = FolderSort() { didSet { if sortOrder != oldValue { changed() } } }
    public let limit: Int

    private let searcher: FileSearcher
    private var task: Task<Void, Never>?
    /// In the order they were found.
    private var found: [FileItem] = []
    private var paths: Set<String> = []
    /// Counts searches, so that work for an earlier one can tell.
    private var run = 0
    /// Counts changes to what should be shown.
    private var version = 0
    private var isArranging = false
    /// How the search ended, to be said once everything found is shown.
    private var ending: Phase?

    public init(searcher: FileSearcher = FileSearcher(), limit: Int = 10_000) {
        self.searcher = searcher
        self.limit = limit
    }

    public func start(_ query: NameQuery, in folder: URL, showHidden: Bool = false) {
        task?.cancel()
        run += 1
        (items, found, paths, skippedFolders, ending, isArranging) = ([], [], [], false, nil, false)
        phase = .looking
        onChange?()
        task = Task { [weak self, searcher, limit, run] in
            var ending = Phase.finished
            do {
                for try await news in searcher.search(for: query, in: folder, showHidden: showHidden, limit: limit) {
                    guard !Task.isCancelled, let self else { return }
                    if !take(news) { ending = .full; break }
                }
            } catch {
                if case .failed(let message, _) = FolderModel.failure(error, folder: folder, isTrash: false) { ending = .failed(message) }
            }
            guard !Task.isCancelled, let self, self.run == run else { return }
            task = nil
            self.ending = ending
            arrange()
        }
    }

    /// Never waits, even for a server that has stopped answering.
    public func stop() {
        guard phase == .looking else { return }
        task?.cancel()
        task = nil
        ending = nil
        phase = .stopped
        onChange?()
        arrange()
    }

    /// Returns false when there is no room for more.
    private func take(_ news: FileSearcher.News) -> Bool {
        switch news {
        case .skippedFolder: skippedFolders = true
        case .found(let new):
            for item in new where paths.insert(item.url.standardizedFileURL.path).inserted {
                guard found.count < limit else { return false }
                found.append(item)
            }
            changed()
        }
        return true
    }

    /// Keeps up with an item that was moved or renamed, or if `new` is nil, removed.
    public func relocate(_ old: URL, to new: URL?) {
        let from = old.standardizedFileURL.path
        let moved = found.filter { let path = $0.url.standardizedFileURL.path; return path == from || path.hasPrefix(from + "/") }
        guard !moved.isEmpty else { return }
        let gone = Set(moved.map(\.url))
        found.removeAll { gone.contains($0.url) }
        for item in moved { paths.remove(item.url.standardizedFileURL.path) }
        changed()
        guard let to = new?.standardizedFileURL.path else { return }
        let urls = moved.map { URL(fileURLWithPath: to + $0.url.standardizedFileURL.path.dropFirst(from.count), isDirectory: $0.url.hasDirectoryPath) }
        Task { [weak self, run, read = searcher.read] in
            let items = await Task.detached { urls.compactMap { try? read($0) } }.value
            if let self, self.run == run { _ = take(.found(items)) }
        }
    }

    // MARK: Showing what was found

    private func changed() {
        version += 1
        arrange()
    }

    /// Sorts away from the main thread, a few times a second at most.
    private func arrange() {
        guard !isArranging else { return }
        isArranging = true
        Task { [weak self, run] in
            var shown = -1
            while let self, self.run == run {
                if version != shown {
                    let latest = version, all = found, order = sortOrder
                    let sorted = await Task.detached { order.sorted(all) }.value
                    guard self.run == run else { return }
                    shown = latest
                    if sorted != items {
                        items = sorted
                        onChange?()
                    }
                } else {
                    isArranging = false
                    if let ending {
                        self.ending = nil
                        phase = ending
                        onChange?()
                    }
                    return
                }
                if ending == nil, phase == .looking { try? await Task.sleep(for: .milliseconds(200)) }
            }
        }
    }
}
