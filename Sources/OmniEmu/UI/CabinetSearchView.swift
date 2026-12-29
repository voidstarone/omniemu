import AppKit

/// Spotlight-style quick search over the cabinet: a dimmed backdrop, a
/// floating rounded panel with a large search field, and the best matches
/// listed under it as the user types. Up/Down move the highlight, Return
/// (or a click) chooses, Escape or a click outside the panel dismisses.
@MainActor
final class CabinetSearchView: NSView {
    private static let panelWidth: CGFloat = 680
    private static let rowHeight: CGFloat = 48
    private static let maxResults = 8
    /// The panel's top edge sits this far down the view, like Spotlight.
    private static let topFraction: CGFloat = 0.22

    /// Called with the chosen game after the search has closed.
    var onChoose: ((GameDefinition) -> Void)?
    /// Called whenever the search closes, chosen or not.
    var onDismiss: (() -> Void)?

    private let search: (String, Int) -> [GameDefinition]
    private let panel = NSVisualEffectView()
    private let field = NSTextField()
    private let separator = NSBox()
    private let scrollView = NSScrollView()
    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: String(localized: "No Results"))
    private var resultsHeight: NSLayoutConstraint!
    private var results: [GameDefinition] = []

    var isOpen: Bool { !isHidden }

    /// `search` returns up to the given number of games for a query.
    init(search: @escaping (String, Int) -> [GameDefinition]) {
        self.search = search
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Open / close

    /// Shows the search empty and puts the keyboard in its field.
    func present() {
        field.stringValue = ""
        reloadResults()
        isHidden = false
        window?.makeFirstResponder(field)
    }

    func dismiss() {
        guard isOpen else { return }
        isHidden = true
        onDismiss?()
    }

    private func choose(row: Int) {
        guard results.indices.contains(row) else { return }
        let game = results[row]
        dismiss()
        onChoose?(game)
    }

    // MARK: - Layout

    private func build() {
        panel.material = .hudWindow
        panel.blendingMode = .withinWindow
        panel.state = .active
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 16
        panel.layer?.masksToBounds = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)

        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: String(localized: "Search")) ?? NSImage())
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(icon)

        field.placeholderString = String(localized: "Search Games")
        field.font = .systemFont(ofSize: 28, weight: .light)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(field)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(separator)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("game"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        // Keyboard stays in the field; the table only shows the highlight.
        table.refusesFirstResponder = true
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(emptyLabel)

        resultsHeight = scrollView.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.widthAnchor.constraint(equalToConstant: Self.panelWidth),
            NSLayoutConstraint(item: panel, attribute: .top, relatedBy: .equal, toItem: self, attribute: .bottom, multiplier: Self.topFraction, constant: 0),

            icon.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 28),

            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),

            separator.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            separator.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 14),

            scrollView.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 6),
            resultsHeight,
            scrollView.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -6),

            emptyLabel.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
    }

    // MARK: - Results

    private func reloadResults() {
        let query = field.stringValue.trimmingCharacters(in: .whitespaces)
        results = search(query, Self.maxResults)
        table.reloadData()
        let hasQuery = !query.isEmpty
        separator.isHidden = !hasQuery
        emptyLabel.isHidden = !hasQuery || !results.isEmpty
        let rows = results.isEmpty ? (hasQuery ? 1 : 0) : results.count
        resultsHeight.constant = CGFloat(rows) * Self.rowHeight
        if !results.isEmpty {
            highlight(row: 0)
        }
    }

    private func highlight(row: Int) {
        guard !results.isEmpty else { return }
        let clamped = min(max(row, 0), results.count - 1)
        table.selectRowIndexes([clamped], byExtendingSelection: false)
        table.scrollRowToVisible(clamped)
    }

    @objc private func rowClicked() {
        choose(row: table.clickedRow)
    }

    // MARK: - Mouse

    /// A click on the dimmed backdrop, outside the panel, dismisses.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !panel.frame.contains(point) {
            dismiss()
        }
    }

    /// While open, the backdrop swallows clicks meant for the grid below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOpen else { return nil }
        return super.hitTest(point) ?? self
    }
}

// MARK: - Field

extension CabinetSearchView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        reloadResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            highlight(row: table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)):
            highlight(row: table.selectedRow - 1)
        case #selector(NSResponder.insertNewline(_:)):
            choose(row: table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
        default:
            return false
        }
        return true
    }
}

// MARK: - Table

extension CabinetSearchView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("CabinetSearchResult")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? CabinetSearchResultView
            ?? CabinetSearchResultView(identifier: identifier)
        cell.show(results[row])
        return cell
    }
}

/// One result row: the title, with console and year under it.
@MainActor
private final class CabinetSearchResultView: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        title.font = .systemFont(ofSize: 17, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func show(_ game: GameDefinition) {
        title.stringValue = game.displayTitle
        detail.stringValue = [game.consoleTitle, game.year].compactMap { $0 }.joined(separator: " · ")
    }
}
