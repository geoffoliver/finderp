import AppKit

/// Asks for a path. An ordinary macOS window, like Settings.
final class GoToFolderController: NSWindowController {
    let field = NSTextField()
    let message = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Go", target: nil, action: nil)
    /// Goes to a path, and returns what was wrong if it could not.
    private let onGo: (String) async -> String?

    init(onGo: @escaping (String) async -> String?) {
        self.onGo = onGo
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 130), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Go to Folder"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        field.placeholderString = "~/Documents"
        field.setAccessibilityLabel("Path")
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.target = self
        button.action = #selector(go(_:))
        button.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: window, action: #selector(NSWindow.performClose(_:)))
        cancel.keyEquivalent = "\u{1B}"
        let buttons = NSStackView(views: [cancel, button])
        let stack = NSStackView(views: [NSTextField(labelWithString: "Go to the folder:"), field, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 420),
            field.widthAnchor.constraint(equalToConstant: 380), message.widthAnchor.constraint(equalToConstant: 380),
            buttons.trailingAnchor.constraint(equalTo: field.trailingAnchor),
        ])
        window.initialFirstResponder = field
        window.center()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        message.stringValue = ""
        window?.makeKeyAndOrderFront(sender)
        window?.makeFirstResponder(field)
    }

    @objc func go(_ sender: Any?) {
        guard button.isEnabled else { return }
        button.isEnabled = false
        message.stringValue = ""
        let typed = field.stringValue
        Task {
            let problem = await onGo(typed)
            button.isEnabled = true
            // Closed while waiting for a slow server.
            guard window?.isVisible == true else { return }
            if let problem { message.stringValue = problem } else { window?.close() }
        }
    }
}
