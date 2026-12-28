import AppKit

/// Editable list of MAME port overrides: one row per port, with a port
/// picker (common ports listed, any MAME port can be typed) and the input
/// sequence MAME should read for it. The + and − buttons under the table
/// add and remove rows. Used inline for the global controls in
/// Preferences and in the per-game controls sheet of Get Info; the
/// editing rules live in `MAMEPortOverrideRows`.
@MainActor
final class MAMEPortOverridesEditorView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSComboBoxDelegate {
    /// Called with the overrides after every edit that leaves the rows
    /// valid; an invalid edit shows its error under the table instead.
    var onChange: ((MAMEPortOverrides) -> Void)?
    /// Called after every edit, valid or not (to mark a draft dirty).
    var onEdit: (() -> Void)?
    /// What a port uses without an override here, shown as the sequence
    /// placeholder (nil shows a generic hint).
    var fallbackSequence: (String) -> String? = { _ in nil } {
        didSet { table.reloadData() }
    }

    private var rows = MAMEPortOverrideRows()
    private let table = NSTableView()
    private let addRemoveControl = NSSegmentedControl()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    private enum Column {
        static let port = NSUserInterfaceItemIdentifier("mamePorts.port")
        static let sequence = NSUserInterfaceItemIdentifier("mamePorts.sequence")
    }

    private enum Segment {
        static let add = 0
        static let remove = 1
    }

    /// - Parameter tableHeight: height of the scrolling table.
    init(tableHeight: CGFloat = 140) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let portColumn = PrefsLayout.makeColumn(identifier: Column.port.rawValue, title: String(localized: "MAME port"), width: 170)
        let sequenceColumn = PrefsLayout.makeColumn(identifier: Column.sequence.rawValue, title: String(localized: "Input sequence"), width: 300)
        portColumn.minWidth = 140
        sequenceColumn.minWidth = 160
        table.addTableColumn(portColumn)
        table.addTableColumn(sequenceColumn)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(String(localized: "MAME port overrides"))
        let scroll = PrefsLayout.makeScrollView(for: table)

        addRemoveControl.segmentCount = 2
        addRemoveControl.trackingMode = .momentary
        addRemoveControl.segmentStyle = .smallSquare
        addRemoveControl.setImage(NSImage(named: NSImage.addTemplateName), forSegment: Segment.add)
        addRemoveControl.setImage(NSImage(named: NSImage.removeTemplateName), forSegment: Segment.remove)
        addRemoveControl.setToolTip(String(localized: "Add a port override"), forSegment: Segment.add)
        addRemoveControl.setToolTip(String(localized: "Remove the selected override"), forSegment: Segment.remove)
        addRemoveControl.setEnabled(false, forSegment: Segment.remove)
        addRemoveControl.target = self
        addRemoveControl.action = #selector(addRemoveClicked(_:))
        addRemoveControl.translatesAutoresizingMaskIntoConstraints = false

        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scroll)
        addSubview(addRemoveControl)
        addSubview(errorLabel)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.heightAnchor.constraint(equalToConstant: tableHeight),

            addRemoveControl.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -1),
            addRemoveControl.leadingAnchor.constraint(equalTo: leadingAnchor),

            errorLabel.topAnchor.constraint(equalTo: addRemoveControl.bottomAnchor, constant: 4),
            errorLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            errorLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            errorLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Replaces the rows with stored overrides and clears any error.
    func load(_ overrides: MAMEPortOverrides) {
        rows = MAMEPortOverrideRows(overrides)
        showError(nil)
        table.reloadData()
        updateRemoveEnabled()
    }

    /// The rows as edited, unvalidated (for drafts validated on save).
    var editedRows: MAMEPortOverrideRows { rows }

    /// Ends any edit in progress, then returns the overrides the rows
    /// describe. Throws (and shows) the validation error when a row is
    /// incomplete or invalid.
    func validatedOverrides() throws -> MAMEPortOverrides {
        window?.makeFirstResponder(nil)
        do {
            let overrides = try rows.overrides()
            showError(nil)
            return overrides
        } catch {
            showError(error.localizedDescription)
            throw error
        }
    }

    // MARK: - Editing

    @objc private func addRemoveClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case Segment.add:
            let index = rows.addRow()
            table.reloadData()
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
            table.editColumn(0, row: index, with: nil, select: true)
        case Segment.remove:
            let selected = table.selectedRow
            guard selected >= 0 else { return }
            rows.removeRow(at: selected)
            table.reloadData()
            commit()
        default:
            break
        }
        updateRemoveEnabled()
    }

    /// Reports the rows upward when they validate; shows the error when not.
    private func commit() {
        onEdit?()
        do {
            let overrides = try rows.overrides()
            showError(nil)
            onChange?(overrides)
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func showError(_ message: String?) {
        errorLabel.stringValue = message ?? ""
        errorLabel.isHidden = message == nil
    }

    private func updateRemoveEnabled() {
        addRemoveControl.setEnabled(table.selectedRow >= 0, forSegment: Segment.remove)
    }

    /// The table row and column of a cell's control; nil when it left the table.
    private func position(of control: NSView) -> (row: Int, column: NSUserInterfaceItemIdentifier)? {
        let row = table.row(for: control)
        let column = table.column(for: control)
        guard row >= 0, column >= 0, row < rows.rows.count else { return nil }
        return (row, table.tableColumns[column].identifier)
    }

    private func store(_ text: String, row: Int, column: NSUserInterfaceItemIdentifier) {
        if column == Column.port {
            rows.setPort(text, at: row)
            // The fallback placeholder follows the port.
            table.reloadData(
                forRowIndexes: IndexSet(integer: row),
                columnIndexes: IndexSet(integer: table.column(withIdentifier: Column.sequence))
            )
        } else {
            rows.setSequence(text, at: row)
        }
        commit()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let position = position(of: field) else { return }
        store(field.stringValue, row: position.row, column: position.column)
    }

    /// A port picked from the list; the combo box has not updated its
    /// string value yet when this arrives.
    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let combo = notification.object as? NSComboBox,
              let port = combo.objectValueOfSelectedItem as? String,
              let position = position(of: combo) else { return }
        store(port, row: position.row, column: position.column)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier, rows.rows.indices.contains(row) else { return nil }
        let entry = rows.rows[row]
        if identifier == Column.port {
            let combo = NSComboBox()
            combo.addItems(withObjectValues: MAMEPortOverrides.suggestedPorts)
            combo.numberOfVisibleItems = 12
            combo.completes = true
            combo.isBordered = false
            combo.stringValue = entry.port
            combo.placeholderString = "P1_BUTTON1"
            combo.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            combo.delegate = self
            combo.setAccessibilityLabel(String(localized: "MAME port"))
            return combo
        }
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.stringValue = entry.sequence
        field.placeholderString = placeholder(forPort: entry.port)
        field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Input sequence"))
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveEnabled()
    }

    private func placeholder(forPort port: String) -> String {
        let normalized = port.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalized.isEmpty, let fallback = fallbackSequence(normalized) {
            return fallback
        }
        return "KEYCODE_A OR JOYCODE_1_BUTTON1"
    }
}
