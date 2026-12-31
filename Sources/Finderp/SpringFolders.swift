import AppKit

/// Remembers which windows opened by themselves during a drag, and closes them
/// afterwards, except for one that took the drop.
@MainActor
final class SpringFolders {
    /// Replaced in tests.
    var isMouseDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var close: (String) -> Void = { _ in }
    /// Whether the pointer is outside a pop-up window. Ordinary windows wait for the drag to end.
    var hasLeft: (String) -> Bool = { _ in false }
    /// Paths, in the order they opened.
    private(set) var open: [String] = []
    private var receiver: String?
    private var watching: Task<Void, Never>?
    private var returning: Task<Void, Never>?

    func add(_ id: String) {
        open.append(id)
        // Neither window is always told how a drag ended, least of all one from
        // another app, so this watches the mouse button.
        if watching == nil {
            watching = Task { [weak self] in
                var away: [String: Int] = [:]
                while let self, isMouseDown() {
                    away = Dictionary(uniqueKeysWithValues: open.filter(hasLeft).map { ($0, away[$0, default: 0] + 1) })
                    // Long enough to cut a corner on the way to something inside.
                    if let first = open.firstIndex(where: { away[$0, default: 0] > 4 }) { shut(Array(open[first...])) }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                // The drop itself arrives a moment later.
                try? await Task.sleep(for: .milliseconds(300))
                self?.finish()
            }
        }
    }

    /// A tab is a fresh start, so everything else that opened closes.
    func restart(with id: String) {
        returning?.cancel()
        shut(open.filter { $0 != id })
        if !open.contains(id) { add(id) }
    }

    func remove(_ id: String) { open.removeAll { $0 == id } }

    /// Going back to an earlier window closes the ones opened since, unless the
    /// drag was only crossing it.
    func entered(_ id: String) {
        returning?.cancel()
        guard !open.isEmpty, open.last != id else { return }
        returning = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            let kept = open.firstIndex(of: id).map { $0 + 1 } ?? 0
            shut(Array(open.dropFirst(kept)))
        }
    }

    func dropped(on id: String) { receiver = id }

    private func finish() {
        watching = nil
        returning?.cancel()
        shut(open.filter { $0 != receiver })
        open = []
        receiver = nil
    }

    private func shut(_ ids: [String]) {
        for id in ids.reversed() {
            remove(id)
            close(id)
        }
    }
}
