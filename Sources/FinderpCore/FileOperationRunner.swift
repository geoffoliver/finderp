import Foundation
import Synchronization

/// Carries out one operation on one background thread, then is thrown away.
final class FileOperationRunner {
    private enum Placement { case exact, unique, replace }

    private let trash: TrashCan
    private let cancelled: CancelFlag
    private let progressInterval: Duration
    private let onProgress: FileOperationQueue.ProgressHandler
    private let onConflict: FileOperationQueue.ConflictHandler

    private var result = FileOperationResult()
    private var steps: [UndoRecord.Step] = []
    private var standingChoice: ConflictChoice?
    private var progress = FileOperationProgress()
    private var lastReport: ContinuousClock.Instant?

    init(trash: TrashCan, cancelled: CancelFlag, progressInterval: Duration,
         onProgress: @escaping FileOperationQueue.ProgressHandler, onConflict: @escaping FileOperationQueue.ConflictHandler) {
        self.trash = trash
        self.cancelled = cancelled
        self.progressInterval = progressInterval
        self.onProgress = onProgress
        self.onConflict = onConflict
    }

    func run(_ operation: FileOperation) -> FileOperationResult {
        let action: UndoRecord.Action?
        switch operation {
        case .copy(let urls, let folder):
            action = .copy
            transfer(Self.outermost(urls), into: folder, moving: false)
        case .move(let urls, let folder):
            action = .move
            transfer(Self.outermost(urls), into: folder, moving: true)
        case .duplicate(let urls):
            action = .duplicate
            duplicate(urls)
        case .makeAlias(let urls):
            action = .makeAlias
            each(urls, makeAlias)
        case .rename(let url, let name):
            action = .rename
            each([url]) { try rename($0, to: name) }
        case .newFolder(let folder):
            action = .newFolder
            each([folder], makeFolder)
        case .trash(let urls):
            action = .trash
            each(Self.outermost(urls), moveToTrash)
        case .deletePermanently(let urls):
            action = nil
            each(Self.outermost(urls), delete)
        case .label(let urls, let change):
            action = .label
            each(urls) { url in try tag(url) { TagStore.State(tags: change.applied(to: $0.tags)) } }
        case .undo(let record):
            action = record.action
            undo(record)
        }
        if let action, !steps.isEmpty { result.undo = UndoRecord(action: action, steps: steps) }
        return result
    }

    /// Leaves out repeats, and items inside a folder that is also listed.
    private static func outermost(_ urls: [URL]) -> [URL] {
        let paths = Set(urls.map(\.path))
        var seen: Set<String> = []
        return urls.filter { url in
            guard seen.insert(url.path).inserted else { return false }
            var parent = (url.path as NSString).deletingLastPathComponent
            while parent != "/", !parent.isEmpty {
                if paths.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return url.path == "/" || !paths.contains("/")
        }
    }

    /// Does `work` for each item. A failure is recorded and the rest continue.
    private func each(_ urls: [URL], _ work: (URL) throws -> Void) {
        progress.totalItems = urls.count
        for (index, url) in urls.enumerated() {
            progress.itemName = Self.name(of: url)
            report()
            do {
                if cancelled.isSet { throw Cancelled() }
                try work(url)
            } catch is Cancelled {
                result.wasCancelled = true
                return
            } catch {
                fail(url, error)
                if case .disconnected = result.failures.last?.error {
                    // Each of the rest could wait minutes to find out the same.
                    result.failures += urls[(index + 1)...].map { .init(url: $0, error: .disconnected(name: Self.name(of: $0))) }
                    return
                }
            }
            progress.completedItems += 1
        }
        report(now: true)
    }

    // MARK: Copying and moving

    private func transfer(_ sources: [URL], into folder: URL, moving: Bool) {
        var info = stat()
        guard stat(folder.path, &info) == 0 else { return fail(folder, SystemError(code: errno)) }
        guard info.isDirectory else { return fail(folder, FileOperationError.notAFolder(name: Self.name(of: folder))) }
        let device = info.st_dev
        let sizes = measure(sources) { !moving || (try? FileTree.info($0).st_dev) != device }
        let real = folder.resolvingSymlinksInPath().path, disk = MountedDisks.current().disk(holding: real)
        copyEach(sources, sizes: sizes) { source in
            func isStillThere() -> Bool { MountedDisks.current().disk(holding: real) == disk }
            // A lost disk can leave a folder behind, which is not where this should go.
            guard isStillThere() else { throw FileOperationError.disconnected(name: Self.name(of: source)) }
            do { try transfer(source, into: folder, folderInfo: info, moving: moving) } catch where !(error is Cancelled) && !isStillThere() {
                throw FileOperationError.disconnected(name: Self.name(of: source))
            }
        }
    }

    private func duplicate(_ sources: [URL]) {
        copyEach(sources, sizes: measure(sources) { _ in true }) { source in
            let folder = source.deletingLastPathComponent()
            try transfer(source, into: folder, folderInfo: Self.following(folder), moving: false)
        }
    }

    /// How much there is to copy. Problems are left for the copying to report.
    private func measure(_ urls: [URL], _ isCopied: (URL) -> Bool) -> [URL: Int64] {
        var sizes: [URL: Int64] = [:]
        for url in urls where !cancelled.isSet && isCopied(url) {
            sizes[url] = try? FileTree.scan(url, cancelled: cancelled).bytes
        }
        progress.totalBytes = sizes.values.reduce(0, +)
        return sizes
    }

    private func copyEach(_ sources: [URL], sizes: [URL: Int64], _ work: (URL) throws -> Void) {
        var finished: Int64 = 0
        each(sources) { source in
            defer {
                if !cancelled.isSet { finished += sizes[source] ?? 0 }
                progress.completedBytes = finished
            }
            try work(source)
        }
    }

    private func transfer(_ source: URL, into folder: URL, folderInfo: stat, moving: Bool) throws {
        let info = try FileTree.info(source), name = Self.name(of: source)
        if moving { try refuseDisk(source) }
        if FileTree.contains(info, folder) { throw FileOperationError.insideItself(name: name) }
        let parent = source.deletingLastPathComponent()
        let isInPlace = try FileTree.isSame(Self.following(parent), folderInfo)
        if moving && isInPlace { return }

        let final = Self.url(name, in: folder, like: info)
        var placement = isInPlace ? Placement.unique : .exact
        var mustCopy = !moving || info.st_dev != folderInfo.st_dev
        var partial: URL?, flags: UInt32 = 0
        defer { if let partial { FileTree.discard(partial) } }

        // Goes round again only if something else took the name meanwhile.
        for _ in 0..<20 {
            if placement == .exact, let existing = try? FileTree.info(final) {
                switch try ask(FileConflict(source: source, existing: final, hasTrash: trash.exists(folder))) {
                case .skip:
                    result.skipped.append(source)
                    return
                case .stop: throw Cancelled()
                case .keepBoth: placement = .unique
                case .replace:
                    if FileTree.contains(existing, parent) { throw FileOperationError.containsOriginal(name: name) }
                    placement = .replace
                }
            }
            if mustCopy, partial == nil {
                let hidden = Self.hidden(in: folder, like: info)
                partial = hidden
                try copy(source, info, to: hidden, moving: moving)
                flags = FileTree.unlock(hidden)
            }
            if cancelled.isSet { throw Cancelled() }
            do {
                let placed = try place(partial ?? source, at: final, info, placement)
                if partial != nil {
                    partial = nil
                    FileTree.lock(placed, flags)
                }
                result.created.append(placed)
                if moving, mustCopy {
                    do { try FileManager.default.removeItem(at: source) } catch { throw FileOperationError.originalNotRemoved(name: name) }
                }
                steps.append(moving ? .move(from: placed, to: source) : .remove(placed))
                return
            } catch let error as SystemError where error.code == EXDEV && !mustCopy {
                mustCopy = true
            } catch let error as SystemError where error.code == EEXIST {
                placement = .exact
            }
        }
        throw FileOperationError.nameTaken(name: name)
    }

    /// Copies to a hidden name. Before a move, checks the original can be
    /// removed; afterwards, that the copy is complete and still up to date.
    private func copy(_ source: URL, _ info: stat, to hidden: URL, moving: Bool) throws {
        var before: FileTree.Scan?
        if moving {
            if info.isLocked { throw FileOperationError.locked(name: Self.name(of: source)) }
            guard access(source.deletingLastPathComponent().path, W_OK) == 0 else { throw SystemError(code: errno) }
            let scan = try FileTree.scan(source, cancelled: cancelled)
            if scan.containsDisk { throw FileOperationError.containsDisk(name: Self.name(of: source)) }
            before = scan
        }
        let start = progress.completedBytes
        try FileTree.copy(source, to: hidden, cancelled: cancelled) { [self] bytes in
            progress.completedBytes = start + bytes
            report()
        }
        guard let before else { return }
        let after = try FileTree.scan(source, cancelled: cancelled)
        guard after == before, try before.isComplete(in: FileTree.scan(hidden, cancelled: cancelled)) else {
            throw FileOperationError.changed(name: Self.name(of: source))
        }
    }

    /// Gives an item its real name. Throws EEXIST if that is taken.
    private func place(_ item: URL, at final: URL, _ info: stat, _ placement: Placement) throws -> URL {
        switch placement {
        case .exact: try FileTree.rename(item, to: final)
        case .unique: return try firstFree(.copy, final.lastPathComponent, in: final.deletingLastPathComponent(), info) { try FileTree.rename(item, to: $0) }
        case .replace: try replace(final) { try FileTree.rename(item, to: final) }
        }
        return final
    }

    /// Moves the old item out of the way, and puts it back if `work` fails.
    private func replace(_ existing: URL, _ work: () throws -> Void) throws {
        guard let info = try? FileTree.info(existing) else { return try work() }
        var old: URL?, isInTrash = true
        do { old = try trash.move(existing) } catch where Self.meansNoTrash(error) {
            let hidden = Self.hidden(in: existing.deletingLastPathComponent(), like: info)
            try FileTree.rename(existing, to: hidden)
            (old, isInTrash) = (hidden, false)
        }
        do { try work() } catch {
            guard let old else { throw error }
            do { try FileTree.rename(old, to: existing) } catch {
                throw FileOperationError.notPutBack(name: existing.lastPathComponent, path: old.path)
            }
            throw error
        }
        guard let old else { return }
        if isInTrash { steps.append(.restore(fromTrash: old, to: existing)) } else { FileTree.discard(old) }
    }

    /// Waits for an answer without missing a cancel.
    private func ask(_ conflict: FileConflict) throws -> ConflictChoice {
        if let standingChoice { return standingChoice }
        final class Reply: Sendable { let answer = Mutex<ConflictAnswer?>(nil) }
        let reply = Reply(), answered = DispatchSemaphore(value: 0)
        let question = Task { [onConflict] in
            let answer = await onConflict(conflict)
            reply.answer.withLock { $0 = answer }
            answered.signal()
        }
        while answered.wait(timeout: .now() + 0.1) == .timedOut {
            if cancelled.isSet { question.cancel(); throw Cancelled() }
        }
        guard !cancelled.isSet, let answer = reply.answer.withLock({ $0 }) else { throw Cancelled() }
        if answer.forAll { standingChoice = answer.choice }
        return answer.choice
    }

    // MARK: Small operations

    private func makeAlias(_ url: URL) throws {
        _ = try FileTree.info(url)
        let folder = url.deletingLastPathComponent()
        let data = try url.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        let hidden = folder.appending(path: Self.hiddenName(), directoryHint: .notDirectory)
        defer { FileTree.discard(hidden) }
        try URL.writeBookmarkData(data, to: hidden)
        let aliasInfo = try FileTree.info(hidden)
        made(try firstFree(.alias, Self.name(of: url), in: folder, aliasInfo) { try FileTree.rename(hidden, to: $0) })
    }

    private func makeFolder(_ folder: URL) throws {
        let info = try Self.following(folder)
        guard info.isDirectory else { throw FileOperationError.notAFolder(name: Self.name(of: folder)) }
        made(try firstFree(.plain, "untitled folder", in: folder, info) {
            guard mkdir($0.path, 0o777) == 0 else { throw SystemError(code: errno) }
        })
    }

    private func made(_ url: URL) {
        result.created.append(url)
        steps.append(.remove(url))
    }

    private func rename(_ url: URL, to typed: String) throws {
        let old = url.lastPathComponent, new = try FileNames.stored(typed, replacing: old)
        let info = try FileTree.info(url)
        try refuseDisk(url)
        if new == old { return }
        let final = Self.url(new, in: url.deletingLastPathComponent(), like: info)
        // Changing only capitals finds the item itself under the new name.
        if new.lowercased() == old.lowercased(), let found = try? FileTree.info(final), FileTree.isSame(found, info) {
            guard Darwin.rename(url.path, final.path) == 0 else { throw SystemError(code: errno) }
        } else {
            do { try FileTree.rename(url, to: final) } catch let error as SystemError where error.code == EEXIST {
                throw FileOperationError.nameTaken(name: new)
            }
        }
        result.created.append(final)
        steps.append(.move(from: final, to: url))
    }

    private func moveToTrash(_ url: URL) throws {
        _ = try FileTree.info(url)
        try refuseDisk(url)
        do {
            if let new = try trash.move(url) { steps.append(.restore(fromTrash: new, to: url)) }
        } catch where Self.meansNoTrash(error) { result.withoutTrash.append(url) }
    }

    private func delete(_ url: URL) throws {
        _ = try FileTree.info(url)
        try refuseDisk(url)
        if try FileTree.scan(url, cancelled: cancelled).containsDisk { throw FileOperationError.containsDisk(name: Self.name(of: url)) }
        try FileManager.default.removeItem(at: url)
        result.deleted.append(url)
    }

    private func tag(_ url: URL, _ change: (TagStore.State) -> TagStore.State) throws {
        let old = try TagStore.read(url), new = change(old)
        if new == old { return }
        try TagStore.write(new, to: url)
        steps.append(.tag(url, old))
    }

    // MARK: Undo

    private func undo(_ record: UndoRecord) {
        let steps = Array(record.steps.reversed())
        let copied = steps.compactMap { if case .move(let from, let to) = $0, Self.isOnAnotherDisk(from, to) { from } else { nil } }
        let sizes = measure(copied) { _ in true }
        var index = 0
        copyEach(steps.map { step in
            switch step { case .move(let url, _), .remove(let url), .restore(_, let url), .tag(let url, _): url }
        }, sizes: sizes) { _ in
            defer { index += 1 }
            switch steps[index] {
            case .remove(let url):
                _ = try FileTree.info(url)
                guard let new = try trash.move(url) else { return }
                self.steps.append(.restore(fromTrash: new, to: url))
            case .tag(let url, let state): try tag(url) { _ in state }
            case .restore(let old, let url):
                try moveExactly(old, to: url)
                self.steps.append(.remove(url))
            case .move(let from, let to):
                try moveExactly(from, to: to)
                self.steps.append(.move(from: to, to: from))
            }
        }
    }

    private static func isOnAnotherDisk(_ from: URL, _ to: URL) -> Bool {
        guard let a = try? FileTree.info(from), let b = try? following(to.deletingLastPathComponent()) else { return false }
        return a.st_dev != b.st_dev
    }

    /// Moves to an exact place, on any disk, only if nothing is there.
    private func moveExactly(_ from: URL, to: URL) throws {
        let info = try FileTree.info(from)
        // Undoing a change of capitals finds the item itself in the way.
        if let there = try? FileTree.info(to) {
            guard FileTree.isSame(there, info), from.path.lowercased() == to.path.lowercased() else {
                throw FileOperationError.nameTaken(name: to.lastPathComponent)
            }
            guard Darwin.rename(from.path, to.path) == 0 else { throw SystemError(code: errno) }
            result.created.append(to)
            return
        }
        do { try FileTree.rename(from, to: to) } catch let error as SystemError where error.code == EXDEV {
            let hidden = Self.hidden(in: to.deletingLastPathComponent(), like: info)
            defer { FileTree.discard(hidden) }
            try copy(from, info, to: hidden, moving: true)
            let flags = FileTree.unlock(hidden)
            try FileTree.rename(hidden, to: to)
            FileTree.lock(to, flags)
            do { try FileManager.default.removeItem(at: from) } catch {
                throw FileOperationError.originalNotRemoved(name: from.lastPathComponent)
            }
        }
        result.created.append(to)
    }

    // MARK: Helpers

    private func firstFree(_ style: FileNames.Style, _ name: String, in folder: URL, _ info: stat, _ work: (URL) throws -> Void) throws -> URL {
        for candidate in FileNames.candidates(style, for: name, isFolder: info.isDirectory && !Self.isPackage(name, in: folder)) {
            if cancelled.isSet { throw Cancelled() }
            let url = Self.url(candidate, in: folder, like: info)
            do {
                try work(url)
                return url
            } catch let error as SystemError where error.code == EEXIST { continue }
        }
        throw FileOperationError.nameTaken(name: name)
    }

    /// Packages are folders whose extension matters, such as "Thing.app".
    private static func isPackage(_ name: String, in folder: URL) -> Bool {
        let url = URL(fileURLWithPath: folder.path).appending(path: name, directoryHint: .isDirectory)
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
    }

    private func refuseDisk(_ url: URL) throws {
        let isDisk = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isVolumeKey]).isVolume
        if isDisk == true || url.path == "/" { throw FileOperationError.isDisk(name: Self.name(of: url)) }
    }

    private static func following(_ folder: URL) throws -> stat {
        var info = stat()
        guard stat(folder.path, &info) == 0 else { throw SystemError(code: errno, path: folder.path) }
        return info
    }

    private static func name(of url: URL) -> String {
        url.path == "/" ? FileManager.default.displayName(atPath: "/") : url.lastPathComponent
    }

    private static func url(_ name: String, in folder: URL, like info: stat) -> URL {
        folder.appending(path: name, directoryHint: info.isDirectory ? .isDirectory : .notDirectory)
    }

    private static func hiddenName() -> String { ".finderp-\(UUID().uuidString)" }
    private static func hidden(in folder: URL, like info: stat) -> URL { url(hiddenName(), in: folder, like: info) }

    private static func meansNoTrash(_ error: any Error) -> Bool { (error as? CocoaError)?.code == .featureUnsupported }

    private func report(now: Bool = false) {
        if !now, let lastReport, ContinuousClock.now - lastReport < progressInterval { return }
        lastReport = .now
        onProgress(progress)
    }

    private func fail(_ url: URL, _ error: any Error) { result.failures.append(.init(url: url, error: Self.explain(error, url))) }

    private static func explain(_ error: any Error, _ url: URL) -> FileOperationError {
        if let error = error as? FileOperationError { return error }
        let system = error as? SystemError, cocoa = error as NSError
        let code = LostConnection.posixCode(error)
        let culprit = system?.path.map { URL(fileURLWithPath: $0) } ?? url
        switch code {
        case let code? where LostConnection.codes.contains(code): return .disconnected(name: name(of: url))
        case ENOENT: return .missing(name: name(of: culprit))
        case ENOSPC, EDQUOT: return .diskFull(name: name(of: url))
        case EPERM, EACCES:
            return (try? FileTree.info(culprit).isLocked) == true ? .locked(name: name(of: culprit)) : .notPermitted(name: name(of: culprit))
        default: break
        }
        if cocoa.domain == NSCocoaErrorDomain {
            switch cocoa.code {
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return .notPermitted(name: name(of: url))
            case NSFileWriteOutOfSpaceError: return .diskFull(name: name(of: url))
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .missing(name: name(of: url))
            default: break
            }
        }
        return .other(name: name(of: culprit), reason: system.map { String(cString: strerror($0.code)) } ?? error.localizedDescription)
    }
}
