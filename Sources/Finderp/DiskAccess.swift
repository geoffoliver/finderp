import AppKit

/// Full Disk Access, which macOS lets people turn on only in System Settings.
/// Without it macOS asks about the desktop, downloads, each disk and so on, one at a time.
@MainActor
struct DiskAccess {
    var isOn: () -> Bool
    var openSettings: () -> Void

    /// For tests, which must not depend on the Mac they run on.
    static let granted = DiskAccess(isOn: { true }, openSettings: {})

    static let system = DiskAccess(
        // Only Full Disk Access lets an app read this, and trying never makes macOS ask.
        // Having tried also puts the app in the list in System Settings.
        isOn: { canRead("/Library/Application Support/com.apple.TCC/TCC.db") },
        openSettings: {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
        })

    /// False only if reading is not allowed.
    static func canRead(_ path: String) -> Bool {
        let file = open(path, O_RDONLY)
        guard file < 0 else { close(file); return true }
        return ![EPERM, EACCES].contains(errno)
    }
}

/// Asks for Full Disk Access. An ordinary macOS window, like Settings.
final class DiskAccessController: NSWindowController, NSWindowDelegate {
    private let access: DiskAccess
    /// Told once, either way.
    private var onDone: ((_ declined: Bool) -> Void)?
    private var watch: Task<Void, Never>?

    init(access: DiskAccess, onDone: @escaping (_ declined: Bool) -> Void) {
        self.access = access
        self.onDone = onDone
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Finderp"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        let title = NSTextField(wrappingLabelWithString: "Finderp works best with Full Disk Access")
        title.font = .boldSystemFont(ofSize: 15)
        let text = NSTextField(wrappingLabelWithString: """
            Finderp shows you all your files, so macOS will ask about your desktop, your downloads, each disk and so on, one at a time. Turn on Full Disk Access and it won’t need to.

            In System Settings, turn on the switch beside Finderp. macOS may then ask to reopen it. If Finderp isn’t in the list, add it with the + button.
            """)
        for label in [title, text] { label.preferredMaxLayoutWidth = 380 }
        let later = NSButton(title: "Not Now", target: self, action: #selector(decline(_:)))
        later.keyEquivalent = "\u{1B}"
        let settings = NSButton(title: "Open System Settings", target: self, action: #selector(openSettings(_:)))
        settings.keyEquivalent = "\r"
        let buttons = NSStackView()
        for button in [later, settings] { buttons.addView(button, in: .trailing) }
        let words = NSStackView(views: [title, text, buttons])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 10
        words.setCustomSpacing(18, after: text)
        let all = NSStackView(views: [icon, words])
        all.alignment = .top
        all.spacing = 16
        all.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(all)
        window.contentView = content
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: content.topAnchor, constant: 20), words.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            all.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), all.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64),
            title.widthAnchor.constraint(equalToConstant: 380), text.widthAnchor.constraint(equalToConstant: 380),
            buttons.trailingAnchor.constraint(equalTo: text.trailingAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        window.center()
        // macOS says nothing when access is turned on.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.onDone != nil else { return }
                if self.access.isOn() { self.finish(declined: false) }
            }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc func openSettings(_ sender: Any?) { access.openSettings() }
    @objc func decline(_ sender: Any?) { finish(declined: true) }
    func windowWillClose(_ notification: Notification) { finish(declined: true) }

    private func finish(declined: Bool) {
        guard let done = onDone else { return }
        onDone = nil
        watch?.cancel()
        window?.close()
        done(declined)
    }
}
