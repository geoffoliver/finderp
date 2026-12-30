import AppKit
import FinderpCore

/// Lists the operations that are taking a while, each with a Stop button.
/// An ordinary macOS window, like Settings.
final class ProgressWindowController: NSWindowController {
    private let commands: FileCommands
    private let stack = NSStackView()
    private(set) var rows: [ProgressRow] = []

    init(commands: FileCommands) {
        self.commands = commands
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 80), styleMask: [.titled], backing: .buffered, defer: true)
        window.title = "Progress"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        stack.orientation = .vertical
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 400),
        ])
        commands.onJobsChange = { [weak self] in self?.update() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func update() {
        let jobs = commands.shownJobs
        if rows.map({ ObjectIdentifier($0.job) }) != jobs.map({ ObjectIdentifier($0) }) {
            let old = rows
            rows = jobs.map { job in old.first { $0.job === job } ?? ProgressRow(job) }
            for row in old where !rows.contains(row) { row.removeFromSuperview() }
            for row in rows where row.superview == nil { stack.addArrangedSubview(row) }
            resize()
        }
        rows.forEach { $0.update() }
    }

    /// Keeps the top of the window in place.
    private func resize() {
        guard let window, let content = window.contentView else { return }
        guard !rows.isEmpty else { return window.orderOut(nil) }
        let wasVisible = window.isVisible, top = window.frame.maxY
        window.setContentSize(content.fittingSize)
        if wasVisible {
            window.setFrameTopLeftPoint(CGPoint(x: window.frame.minX, y: top))
        } else {
            window.center()
            // Taking the keyboard would interrupt whoever is typing.
            window.orderFront(nil)
        }
    }
}

final class ProgressRow: NSView {
    let job: FileJob
    let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    private let title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    var titleText: String { title.stringValue }

    init(_ job: FileJob) {
        self.job = job
        super.init(frame: .zero)
        title.stringValue = job.title
        title.lineBreakMode = .byTruncatingMiddle
        detail.lineBreakMode = .byTruncatingMiddle
        detail.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        bar.maxValue = 1
        bar.setAccessibilityLabel(job.title)
        stopButton.target = self
        stopButton.action = #selector(stop)
        stopButton.setAccessibilityLabel("Stop \(job.title)")
        for view in [title, detail, bar, stopButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 360),
            title.topAnchor.constraint(equalTo: topAnchor), title.leadingAnchor.constraint(equalTo: leadingAnchor), title.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor), bar.trailingAnchor.constraint(equalTo: stopButton.leadingAnchor, constant: -10),
            stopButton.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4), stopButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            stopButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            detail.topAnchor.constraint(equalTo: stopButton.bottomAnchor, constant: 4), detail.leadingAnchor.constraint(equalTo: leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor), detail.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        update()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update() {
        detail.stringValue = job.detail
        stopButton.isEnabled = !job.isStopping
        bar.isIndeterminate = job.fraction == nil
        if let fraction = job.fraction { bar.doubleValue = fraction } else { bar.startAnimation(nil) }
    }

    @objc private func stop() {
        job.stop()
        update()
    }
}
