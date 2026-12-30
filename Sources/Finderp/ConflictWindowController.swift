import AppKit
import FinderpCore

/// An item's name is taken where it is going.
struct ConflictQuestion: Sendable {
    let conflict: FileConflict
    /// As read from disk just now. Nil if that failed.
    let source: FileItem?
    let existing: FileItem?
    /// Whether the operation has other items, which might also conflict.
    let hasMore: Bool
}

/// Asks what to do about a name that is taken. It holds up only its own
/// operation, so everything else carries on.
final class ConflictWindowController: NSWindowController {
    let forAll = NSButton(checkboxWithTitle: "Do the same for any others", target: nil, action: nil)
    private(set) var buttons: [NSButton] = []
    let messageText: String
    let warningText: String
    private static let choices: [(title: String, choice: ConflictChoice)] = [("Stop", .stop), ("Skip", .skip), ("Replace", .replace), ("Keep Both", .keepBoth)]
    private var reply: CheckedContinuation<ConflictAnswer, Never>?

    init(_ question: ConflictQuestion) {
        let conflict = question.conflict
        messageText = "An item named “\(conflict.existing.nameWithoutDisk)” already exists in “\(conflict.existing.deletingLastPathComponent().displayName)”."
        let isFolder = question.existing?.kind == .folder || conflict.existing.hasDirectoryPath
        warningText = (isFolder ? "Replace swaps the whole folder. Nothing is merged. " : "")
            + (conflict.hasTrash ? "Replace moves the existing item to the Trash." : "This disk has no Trash, so Replace deletes the existing item for good.")
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Name in Use"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let message = NSTextField(wrappingLabelWithString: messageText), warning = NSTextField(wrappingLabelWithString: warningText)
        message.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        warning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        if !conflict.hasTrash { warning.textColor = .systemRed }
        let details = NSGridView(views: [("Existing item:", question.existing), ("New item:", question.source)].map {
            [NSTextField(labelWithString: $0.0), NSTextField(labelWithString: Self.describe($0.1))]
        })
        details.column(at: 0).xPlacement = .trailing
        details.rowSpacing = 4
        details.setContentHuggingPriority(.required, for: .horizontal)
        forAll.isHidden = !question.hasMore
        buttons = Self.choices.map { NSButton(title: $0.title, target: self, action: #selector(choose(_:))) }
        // Return keeps everything, so it cannot destroy anything by accident.
        buttons.last?.keyEquivalent = "\r"
        buttons.first?.keyEquivalent = "\u{1B}"
        buttons[2].hasDestructiveAction = !conflict.hasTrash
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [space] + buttons)
        let stack = NSStackView(views: [message, details, warning, forAll, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 440),
            message.widthAnchor.constraint(equalToConstant: 400), warning.widthAnchor.constraint(equalToConstant: 400),
            row.widthAnchor.constraint(equalToConstant: 400),
        ])
        window.setContentSize(content.fittingSize)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func describe(_ item: FileItem?) -> String {
        guard let item else { return "—" }
        let date = "modified \(ListCellView.string(item.modified, relative: true))"
        return item.size.map { "\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)), \(date)" } ?? "\(item.kindDescription), \(date)"
    }

    /// Shows the window and waits. Cancelling the task closes it.
    func ask() async -> ConflictAnswer {
        await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                self.reply = reply
                if Task.isCancelled { return answer(.stop) }
                window?.center()
                showWindow(nil)
            }
        } onCancel: {
            Task { @MainActor in self.answer(.stop) }
        }
    }

    @objc private func choose(_ sender: NSButton) {
        if let index = buttons.firstIndex(of: sender) { answer(Self.choices[index].choice) }
    }

    private func answer(_ choice: ConflictChoice) {
        guard let reply else { return }
        self.reply = nil
        window?.close()
        reply.resume(returning: ConflictAnswer(choice, forAll: forAll.state == .on))
    }
}
