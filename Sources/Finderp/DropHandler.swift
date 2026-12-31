import AppKit
import FinderpCore

/// Decides what a drag over one folder's window would do, for either view.
@MainActor
final class DropHandler {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    let folder: URL
    private let trash: TrashPlace
    var canReceive: () -> Bool = { true }
    /// Shows where things would go. The item is nil for the window's own folder.
    var onTarget: ((_ folder: URL?, _ item: FileItem?) -> Void)?
    var onDrop: ((DropRule.Action, [URL], _ folder: URL) -> Void)?
    var onPromises: (([NSFilePromiseReceiver], _ folder: URL) -> Void)?
    var onEnter: (() -> Void)?
    /// Called when a drag has stayed over a folder, or this folder's own tab, for this many seconds. Nil turns it off.
    var onSpring: ((URL) -> Void)?
    var springDelay: () -> Double? = { nil }

    // Read once for each drag, which asks many times a second.
    private var sequence: Int?
    private var urls: [URL] = []
    private var promises: [NSFilePromiseReceiver] = []
    private var disks = MountedDisks.current()

    private var hovered: URL?
    private var spring: Task<Void, Never>?

    init(folder: URL, trash: TrashPlace) {
        self.folder = folder
        self.trash = trash
    }

    func entered(_ info: any NSDraggingInfo, over item: FileItem?, in view: NSView) -> NSDragOperation {
        onEnter?()
        return updated(info, over: item, in: view)
    }

    func updated(_ info: any NSDraggingInfo, over item: FileItem?, in view: NSView) -> NSDragOperation {
        scroll(view, info)
        let (operation, target, _) = decide(info, over: item)
        onTarget?(operation.isEmpty ? nil : target, operation.isEmpty ? nil : Self.holder(item))
        hover(Self.holder(item).map(\.url).flatMap { isInsideDragged($0) ? nil : $0 })
        return operation
    }

    /// Over the tab of the folder's own window, which opens sooner than a folder does.
    func updatedOverTab(_ info: any NSDraggingInfo) -> NSDragOperation {
        let (operation, target, _) = decide(info, over: nil)
        onTarget?(operation.isEmpty ? nil : target, nil)
        hover(isInsideDragged(folder) ? nil : folder, atMost: 0.3)
        return operation
    }

    func exited() {
        hover(nil)
        onTarget?(nil, nil)
    }

    func perform(_ info: any NSDraggingInfo, over item: FileItem?) -> Bool {
        let (operation, target, action) = decide(info, over: item)
        exited()
        guard !operation.isEmpty else { return false }
        if let action { onDrop?(action, urls, target) } else { onPromises?(promises, target) }
        return true
    }

    /// The item, if things can be put in it.
    private static func holder(_ item: FileItem?) -> FileItem? { item?.kind == .folder && item?.isAlias == false ? item : nil }

    private func isInsideDragged(_ folder: URL) -> Bool {
        let path = folder.standardizedFileURL.path
        return urls.contains { path == $0.standardizedFileURL.path || path.hasPrefix($0.standardizedFileURL.path + "/") }
    }

    /// The action is nil for promised files, which can only be received.
    private func decide(_ info: any NSDraggingInfo, over item: FileItem?) -> (NSDragOperation, URL, DropRule.Action?) {
        if sequence != info.draggingSequenceNumber {
            sequence = info.draggingSequenceNumber
            urls = info.draggingPasteboard.fileURLs
            promises = urls.isEmpty ? info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? [] : []
            disks = .current()
        }
        let mask = info.draggingSourceOperationMask, target = Self.holder(item)?.url ?? folder
        guard canReceive() || item?.isVolume == true else { return ([], target, nil) }
        let isTrash = trash.contains(target)
        // What is already in the Trash has nowhere to go there, and what has not arrived has no need to.
        if isTrash, urls.isEmpty || urls.contains(where: trash.contains) { return ([], target, nil) }
        if urls.isEmpty {
            let offered = [NSDragOperation.copy, .generic, .move].first(where: mask.contains)
            return (promises.isEmpty || FolderPath.isComputer(target) ? [] : offered ?? [], target, nil)
        }
        // Holding Command leaves only "generic". Otherwise it is no promise that
        // the app the file comes from can do without it.
        let canMove = mask.contains(.move) || mask.isSuperset(of: .generic) && !mask.contains(.copy)
        guard let action = DropRule.action(for: urls, into: target, canCopy: mask.contains(.copy) && !isTrash, canMove: canMove, disks: disks) else { return ([], target, nil) }
        return (action == .copy ? .copy : mask.contains(.move) ? .move : .generic, target, action)
    }

    private func hover(_ folder: URL?, atMost longest: Double = .infinity) {
        guard folder != hovered else { return }
        hovered = folder
        spring?.cancel()
        guard let folder, let delay = springDelay() else { return }
        spring = Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(delay, longest)))
            if !Task.isCancelled { self?.onSpring?(folder) }
        }
    }

    /// Scrolls while a drag is held near the top or bottom. AppKit repeats its
    /// updates even if the mouse is still.
    private func scroll(_ view: NSView, _ info: any NSDraggingInfo) {
        let visible = view.visibleRect, y = view.convert(info.draggingLocation, from: nil).y, margin: CGFloat = 16, step: CGFloat = 12
        guard visible.height > 4 * margin else { return }
        if y > visible.maxY - margin {
            view.scrollToVisible(CGRect(x: visible.minX, y: visible.maxY, width: 1, height: min(step, max(0, view.bounds.maxY - visible.maxY))))
        } else if y < visible.minY + margin {
            view.scrollToVisible(CGRect(x: visible.minX, y: max(view.bounds.minY, visible.minY - step), width: 1, height: 1))
        }
    }
}

extension NSPasteboard {
    var hasFiles: Bool { canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) }
    var fileURLs: [URL] {
        // Some apps give a file's number instead of its path.
        (readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL] ?? []).map { ($0.filePathURL ?? $0 as URL) }
    }

    /// The names go too, for apps that want text.
    func writeFiles(_ urls: [URL]) {
        clearContents()
        writeObjects(urls.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.nameWithoutDisk, forType: .string)
            return item
        })
    }
}

/// Files that another app writes only once it is told where.
enum PromisedFiles {
    /// Collects them in a new temporary folder, which the caller must remove.
    @MainActor
    static func collect(_ promises: [NSFilePromiseReceiver]) async throws -> (folder: URL, files: [URL], failed: Bool) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Finderp-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let queue = OperationQueue()
        let expected = promises.reduce(0) { $0 + max(1, $1.fileTypes.count) }
        let (stream, arrived) = AsyncStream<URL?>.makeStream()
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { @Sendable url, error in arrived.yield(error == nil ? url : nil) }
        }
        var files: [URL] = [], failed = false, count = 0
        for await url in stream {
            if let url { files.append(url) } else { failed = true }
            count += 1
            if count == expected { break }
        }
        return (folder, files, failed)
    }
}
