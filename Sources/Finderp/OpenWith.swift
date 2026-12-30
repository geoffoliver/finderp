import AppKit
import FinderpCore

/// An application that can open what is selected.
struct OpeningApp: @unchecked Sendable {
    let url: URL
    let title: String
    let isDefault: Bool
    /// Never changed once made.
    let icon: NSImage

    private static let queue = DispatchQueue(label: "finderp.open-with", qos: .userInitiated, attributes: .concurrent)

    /// Applications that can open every one of these, with the usual one first.
    static func all(for urls: [URL]) async -> [OpeningApp] {
        await withCheckedContinuation { done in queue.async { done.resume(returning: find(urls)) } }
    }

    private static func find(_ urls: [URL]) -> [OpeningApp] {
        // An alias opens whatever its original does.
        let files = urls.map { ItemOpener.original(of: $0) ?? $0 }
        guard let first = files.first else { return [] }
        let workspace = NSWorkspace.shared
        var common = workspace.urlsForApplications(toOpen: first), usual = workspace.urlForApplication(toOpen: first)
        for file in files.dropFirst() where !common.isEmpty {
            let others = Set(workspace.urlsForApplications(toOpen: file))
            common.removeAll { !others.contains($0) }
            if workspace.urlForApplication(toOpen: file) != usual { usual = nil }
        }
        let names = common.map { FileManager.default.displayName(atPath: $0.path) }
        let apps = zip(common, names).map { url, name in
            // Copies of the same application are told apart by version, or else by place.
            let isShared = names.count { $0 == name } > 1
            let version = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
            let icon = workspace.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            return OpeningApp(url: url, title: isShared ? "\(name) (\(version ?? url.deletingLastPathComponent().path))" : name, isDefault: url == usual, icon: icon)
        }
        return apps.sorted { a, b in a.isDefault != b.isDefault ? a.isDefault : a.title.localizedStandardCompare(b.title) == .orderedAscending }
    }
}

/// Looks for applications each time it opens, without holding anything up.
final class OpenWithMenu: NSMenu, NSMenuDelegate {
    private let folderWindow: () -> FolderWindowController?
    private(set) var looking: Task<Void, Never>?

    init(_ folderWindow: @escaping () -> FolderWindowController?) {
        self.folderWindow = folderWindow
        super.init(title: "Open With")
        delegate = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    // Otherwise every shortcut typed would start a search.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        looking?.cancel()
        let window = folderWindow(), urls = window?.usableItems.map(\.url) ?? []
        guard let window, !urls.isEmpty else { return fill([note("Nothing Selected")]) }
        fill([note("Looking for Applications…")])
        looking = Task { [weak self, weak window] in
            let apps = await OpeningApp.all(for: urls)
            guard !Task.isCancelled, let self, let window else { return }
            var items: [NSMenuItem] = []
            for app in apps {
                let item = NSMenuItem(title: app.isDefault ? app.title + " (default)" : app.title, action: #selector(FolderWindowController.openWithApp(_:)), keyEquivalent: "")
                item.image = app.icon
                item.representedObject = app.url
                items.append(item)
                if app.isDefault, apps.count > 1 { items.append(.separator()) }
            }
            if apps.isEmpty { items.append(note("No Applications Found")) }
            items += [.separator(), NSMenuItem(title: "Other…", action: #selector(FolderWindowController.openWithOther(_:)), keyEquivalent: "")]
            items.forEach { $0.target = window }
            fill(items)
        }
    }

    private func fill(_ items: [NSMenuItem]) {
        removeAllItems()
        items.forEach(addItem)
    }

    private func note(_ title: String) -> NSMenuItem { NSMenuItem(title: title, action: nil, keyEquivalent: "") }
}
