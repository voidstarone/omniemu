import AppKit

/// Small AppKit construction helpers shared by the preferences tab views.
/// Pure layout glue; each tab owns its controls and behavior.
enum PrefsLayout {
    @MainActor static func makeColumn(identifier: String, title: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        return column
    }

    @MainActor static func makeScrollView(for table: NSTableView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        table.frame = NSRect(x: 0, y: 0, width: 360, height: 180)
        table.autoresizingMask = [.width]
        scroll.documentView = table
        return scroll
    }

    @MainActor static func configureField(_ field: NSTextField, placeholder: String = "", delegate: NSTextFieldDelegate) {
        field.placeholderString = placeholder
        field.delegate = delegate
        field.font = .systemFont(ofSize: 13)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @MainActor static func configureButton(_ button: NSButton, title: String, target: AnyObject, action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = target
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    @MainActor static func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    @MainActor static func labeledRow(_ title: String, controls: [NSView], labelWidth: CGFloat = 130) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true

        let row = NSStackView(views: [label] + controls)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    @MainActor static func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}
