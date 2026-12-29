import AppKit

/// Shows files being copied, with a way out.
@MainActor
final class LocalCopySheet: NSObject {
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 380, height: 120), styleMask: [.titled], backing: .buffered, defer: true
    )
    private let bar = NSProgressIndicator()
    private let status = PrefsLayout.hintLabel("")
    private weak var parent: NSWindow?
    private let onCancel: () -> Void

    init(heading text: String, on parent: NSWindow?, onCancel: @escaping () -> Void) {
        self.parent = parent
        self.onCancel = onCancel
        super.init()
        let heading = NSTextField(labelWithString: text)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Until the first piece is copied.
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        bar.maxValue = 1
        bar.setAccessibilityLabel(String(localized: "Copy progress"))
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"

        let stack = PrefsLayout.column(spacing: 10)
        PrefsLayout.addFullWidth(heading, to: stack)
        PrefsLayout.addFullWidth(bar, to: stack)
        PrefsLayout.addFullWidth(status, to: stack)
        stack.addArrangedSubview(cancel)
        let content = NSView()
        content.widthAnchor.constraint(equalToConstant: 380).isActive = true
        PrefsLayout.pin(stack, to: content, inset: 20)
        panel.contentView = content
        parent?.beginSheet(panel)
    }

    func show(_ progress: LocalCopyProgress) {
        bar.isIndeterminate = false
        bar.doubleValue = progress.fraction
        func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        status.stringValue = String(localized: "\(text(progress.copied)) of \(text(progress.total))")
    }

    func close() { parent?.endSheet(panel) }

    @objc private func cancelled() { onCancel() }
}
