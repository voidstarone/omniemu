import AppKit

/// The setup assistant's light gun page: explains what macOS has to allow
/// and shows each step's state with a button to fix it. Renders a
/// `LightGunSetupStatus`; the assistant owns navigation.
@MainActor
final class LightGunSetupPageView: NSView {
    var onEnabledChanged: ((Bool) -> Void)?
    var onAction: ((LightGunSetupItem.Action) -> Void)?

    private let summary = NSTextField(wrappingLabelWithString: "")
    private let enableCheckbox = NSButton(checkboxWithTitle: String(localized: "Use RetroShooter light guns"), target: nil, action: nil)
    private let itemStack = NSStackView()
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
            ? String(localized: "A light gun is connected. macOS has to allow a few things before OmniEmu can use it. Next unlocks once each step below is done.")
            : String(localized: "No light gun is connected. Leave this off if you do not use any; you can turn them on later in Preferences → Features.")
        enableCheckbox.state = status.enabled ? .on : .off
        enableCheckbox.isEnabled = !status.gunConnected
        renderItems(status.items)
    }

    // MARK: - Layout

    private func build() {
        summary.font = .systemFont(ofSize: 12)
        summary.isSelectable = false

        enableCheckbox.font = .systemFont(ofSize: 12, weight: .semibold)
        enableCheckbox.target = self
        enableCheckbox.action = #selector(enableToggled)

        itemStack.orientation = .vertical
        itemStack.alignment = .leading
        itemStack.spacing = 6

        let stack = NSStackView(views: [summary, enableCheckbox, itemStack])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            itemStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
            summary.widthAnchor.constraint(equalTo: stack.widthAnchor),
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
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: item.detail)
        detail.font = .systemFont(ofSize: 11)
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
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
        ])
        return box
    }

    private static func symbol(for state: LightGunSetupItem.State) -> (name: String, label: String, color: NSColor) {
        switch state {
        case .ready: return ("checkmark.circle.fill", String(localized: "Done"), .systemGreen)
        case .waiting: return ("clock", String(localized: "In progress"), .secondaryLabelColor)
        case .needsAction: return ("exclamationmark.circle.fill", String(localized: "Needs your action"), .systemOrange)
        case .failed: return ("xmark.octagon.fill", String(localized: "Failed"), .systemRed)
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
}
