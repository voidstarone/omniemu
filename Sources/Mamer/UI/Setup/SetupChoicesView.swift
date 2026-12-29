import AppKit

/// The setup assistant's list of emulators and cores with a checkbox each.
@MainActor
final class SetupChoicesView: NSView {
    var onSelect: ((SetupChoiceRow.ID, Bool) -> Void)?
    var onLocate: ((SetupChoiceRow.ID) -> Void)?

    private enum Line: Equatable {
        case title(String)
        case choice(SetupChoiceRow)
    }

    private enum Column: String, CaseIterable {
        case checkbox, name, systems, status

        var identifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier(rawValue) }

        var width: CGFloat {
            switch self {
            case .checkbox: 26
            case .name: 140
            case .systems: 180
            case .status: 86
            }
        }
    }

    /// Room for the makers below the consoles.
    private static let creditedRowHeight: CGFloat = 36

    private let table = SetupTableView()
    private var lines: [Line] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func show(_ groups: [SetupChoiceGroup]) {
        let new = groups.flatMap { [.title($0.title)] + $0.rows.map(Line.choice) }
        // Installers report every step; redrawing takes the focus along.
        guard new != lines else { return }
        lines = new
        table.reloadData()
    }

    private func build() {
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.width = column.width
            tableColumn.resizingMask = column == .systems ? .autoresizingMask : []
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 4
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func layout() {
        super.layout()
        // The consoles get the room the other columns leave.
        table.sizeToFit()
    }

    private func choice(of control: NSView) -> SetupChoiceRow? {
        let row = table.row(for: control)
        guard lines.indices.contains(row), case .choice(let choice) = lines[row] else { return nil }
        return choice
    }

    @objc private func checkboxClicked(_ sender: NSButton) {
        guard let choice = choice(of: sender) else { return }
        onSelect?(choice.id, sender.state == .on)
    }

    @objc private func locateClicked(_ sender: NSButton) {
        guard let choice = choice(of: sender) else { return }
        onLocate?(choice.id)
    }
}

extension SetupChoicesView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .title = lines[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .choice(let choice) = lines[row], choice.credit != nil { return Self.creditedRowHeight }
        return tableView.rowHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch lines[row] {
        case .title(let title):
            return Self.cell(Self.label(title, font: .boldSystemFont(ofSize: 11), color: .secondaryLabelColor))
        case .choice(let choice):
            guard let column = tableColumn.flatMap({ Column(rawValue: $0.identifier.rawValue) }) else { return nil }
            let cell = Self.cell(control(for: choice, in: column))
            cell.toolTip = choice.toolTip
            return cell
        }
    }

    private func control(for choice: SetupChoiceRow, in column: Column) -> NSView {
        let color: NSColor = choice.canToggle || choice.isSelected ? .labelColor : .tertiaryLabelColor
        switch column {
        case .checkbox:
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkboxClicked(_:)))
            checkbox.state = choice.isSelected ? .on : .off
            checkbox.isEnabled = choice.canToggle
            checkbox.setAccessibilityLabel(choice.name)
            return checkbox
        case .name:
            return Self.label(choice.name, font: .boldSystemFont(ofSize: 12), color: color)
        case .systems:
            let systems = Self.label(choice.systems, font: .systemFont(ofSize: 11), color: color)
            guard let credit = choice.credit else { return systems }
            let lines = NSStackView(views: [systems, Self.label(credit, font: .systemFont(ofSize: 10), color: .secondaryLabelColor)])
            lines.orientation = .vertical
            lines.alignment = .leading
            lines.spacing = 1
            return lines
        case .status where choice.canLocate:
            let button = NSButton(title: String(localized: "Locate…"), target: self, action: #selector(locateClicked(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            button.setAccessibilityLabel(String(localized: "Locate \(choice.name)"))
            return button
        case .status:
            return Self.label(choice.status, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        }
    }

    private static func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    private static func cell(_ content: NSView) -> NSView {
        let cell = NSTableCellView()
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// Stripes on the see-through box rather than on an opaque background.
private final class SetupTableView: NSTableView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        headerView = nil
        style = .plain
        rowHeight = 23
        backgroundColor = .clear
        floatsGroupRows = false
        intercellSpacing = NSSize(width: 4, height: 2)
        columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func drawBackground(inClipRect clipRect: NSRect) {
        let visible = rows(in: clipRect)
        for row in visible.location ..< NSMaxRange(visible) {
            let color = row.isMultiple(of: 2) ? NSColor(white: 0, alpha: 0.15) : NSColor(white: 1, alpha: 0.03)
            color.setFill()
            rect(ofRow: row).fill(using: .sourceOver)
        }
    }
}
