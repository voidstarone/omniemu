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

    /// A column whose cells are edited in place on one line, scrolling
    /// sideways for text longer than the cell.
    @MainActor static func makeEditableColumn(identifier: String, title: String, width: CGFloat) -> NSTableColumn {
        let column = makeColumn(identifier: identifier, title: title, width: width)
        column.isEditable = true
        (column.dataCell as? NSCell)?.isScrollable = true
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

    /// Small secondary text that wraps.
    @MainActor static func hintLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// Hint text whose links can be clicked.
    @MainActor static func linkLabel(_ text: AttributedString) -> NSTextField {
        let label = hintLabel("")
        // A text field follows links only while selectable, and then draws
        // the text's own attributes, not the field's.
        label.isSelectable = true
        label.allowsEditingTextAttributes = true
        let styled = NSMutableAttributedString(attributedString: NSAttributedString(text))
        styled.addAttributes(
            [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor],
            range: NSRange(location: 0, length: styled.length)
        )
        label.attributedStringValue = styled
        return label
    }

    @MainActor static func column(spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    @MainActor static func buttonRow(_ buttons: [NSButton]) -> NSStackView {
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    /// Fills `container` with `view` from the top; the container may be
    /// taller.
    @MainActor static func pin(_ view: NSView, to container: NSView, inset: CGFloat = 0) {
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: inset),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            view.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -inset),
        ])
    }

    @MainActor static func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

extension NSTableView {
    /// Starts editing the double-clicked cell.
    func editClickedCell() {
        guard clickedRow >= 0, clickedColumn >= 0 else { return }
        editColumn(clickedColumn, row: clickedRow, with: nil, select: true)
    }

    /// Stores a cell edit still in progress. Buttons do not take focus, so
    /// without this a row change would leave the edit on the wrong row.
    func commitCellEdit() {
        guard currentEditor() != nil else { return }
        window?.makeFirstResponder(self)
    }
}
