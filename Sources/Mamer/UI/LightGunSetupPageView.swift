import AppKit

/// The setup wizard's light gun page: explains what macOS has to allow,
/// shows each step's state with a button to fix it, and offers Skip only
/// while no gun is plugged in. Renders a `LightGunSetupStatus`; the
/// wizard owns navigation.
@MainActor
final class LightGunSetupPageView: NSView {
    var onBack: (() -> Void)?
    var onSkip: (() -> Void)?
    var onFinish: (() -> Void)?
    var onEnabledChanged: ((Bool) -> Void)?
    var onAction: ((LightGunSetupItem.Action) -> Void)?

    private let summary = NSTextField(wrappingLabelWithString: "")
    private let enableCheckbox = NSButton(checkboxWithTitle: "Use RetroShooter light guns", target: nil, action: nil)
    private let itemStack = NSStackView()
    private let backButton = NSButton(title: "Back", target: nil, action: nil)
    private let skipButton = NSButton(title: "Skip", target: nil, action: nil)
    private let finishButton = NSButton(title: "Finish", target: nil, action: nil)
    /// Actions of the item rows, by button tag.
    private var rowActions: [LightGunSetupItem.Action] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func render(_ status: LightGunSetupStatus) {
        summary.stringValue = status.gunConnected
            ? "A light gun is connected. macOS has to allow a few things before Mamer can use it. Finish unlocks once each step below is done."
            : "No light gun is connected. Skip this if you do not use light guns; you can turn them on later in Preferences → Features."
        enableCheckbox.state = status.enabled ? .on : .off
        enableCheckbox.isEnabled = !status.gunConnected
        skipButton.isHidden = !status.canSkip
        finishButton.isEnabled = status.canFinish
        renderItems(status.items)
    }

    // MARK: - Layout

    private func build() {
        let title = NSTextField(labelWithString: "Light guns")
        title.font = .systemFont(ofSize: 22, weight: .bold)

        summary.font = .systemFont(ofSize: 13)
        summary.textColor = .secondaryLabelColor

        enableCheckbox.font = .systemFont(ofSize: 14, weight: .semibold)
        enableCheckbox.target = self
        enableCheckbox.action = #selector(enableToggled)

        itemStack.orientation = .vertical
        itemStack.alignment = .leading
        itemStack.spacing = 10

        for button in [backButton, skipButton, finishButton] {
            button.bezelStyle = .rounded
            button.target = self
        }
        backButton.action = #selector(backTapped)
        skipButton.action = #selector(skipTapped)
        finishButton.action = #selector(finishTapped)
        finishButton.keyEquivalent = "\r"

        let footer = NSStackView(views: [NSView(), backButton, skipButton, finishButton])
        footer.orientation = .horizontal
        footer.spacing = 12

        let stack = NSStackView(views: [title, summary, enableCheckbox, itemStack, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 28),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            itemStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
            summary.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
        ])
    }

    private func renderItems(_ items: [LightGunSetupItem]) {
        itemStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowActions = []
        for item in items {
            let row = makeRow(item)
            itemStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: itemStack.widthAnchor).isActive = true
        }
    }

    private func makeRow(_ item: LightGunSetupItem) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 6
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.translatesAutoresizingMaskIntoConstraints = false

        let symbol = Self.symbol(for: item.state)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol.name, accessibilityDescription: symbol.label) ?? NSImage())
        icon.contentTintColor = symbol.color
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: item.detail)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2

        var views: [NSView] = [icon, text]
        if let action = item.action, let actionTitle = item.actionTitle {
            let button = NSButton(title: actionTitle, target: self, action: #selector(rowActionTapped(_:)))
            button.bezelStyle = .rounded
            button.tag = rowActions.count
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            rowActions.append(action)
            views.append(button)
        }

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        box.contentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
        ])
        return box
    }

    private static func symbol(for state: LightGunSetupItem.State) -> (name: String, label: String, color: NSColor) {
        switch state {
        case .ready: return ("checkmark.circle.fill", "Done", .systemGreen)
        case .waiting: return ("clock", "In progress", .secondaryLabelColor)
        case .needsAction: return ("exclamationmark.circle.fill", "Needs your action", .systemOrange)
        case .failed: return ("xmark.octagon.fill", "Failed", .systemRed)
        }
    }

    // MARK: - Actions

    @objc private func enableToggled() {
        onEnabledChanged?(enableCheckbox.state == .on)
    }

    @objc private func rowActionTapped(_ sender: NSButton) {
        guard rowActions.indices.contains(sender.tag) else { return }
        onAction?(rowActions[sender.tag])
    }

    @objc private func backTapped() { onBack?() }
    @objc private func skipTapped() { onSkip?() }
    @objc private func finishTapped() { onFinish?() }
}
