import AppKit

/// Sheet for Get Info's "Find Match…": the user types a name, every source
/// that covers the game searches its own catalog, and the entry the user
/// picks becomes the game's match. Results appear as each source answers.
@MainActor
final class MatchSearchController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    typealias Search = (String) -> AsyncStream<MatchSearchBatch>

    private let gameTitle: String
    private let initialQuery: String
    private let search: Search
    private let onChoose: (MatchCandidate) -> Void

    private var results: [MatchCandidate] = []
    private var failures: [String] = []
    private var running: Task<Void, Never>?

    private let searchField = NSSearchField()
    private let links: LinkOpening
    private let table = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let useButton = NSButton(title: String(localized: "Use Match"), target: nil, action: nil)
    private let viewOnlineButton = NSButton(title: String(localized: "View Online"), target: nil, action: nil)

    private enum Column {
        static let title = NSUserInterfaceItemIdentifier("match.title")
        static let detail = NSUserInterfaceItemIdentifier("match.detail")
        static let source = NSUserInterfaceItemIdentifier("match.source")
    }

    init(
        gameTitle: String, initialQuery: String, search: @escaping Search,
        links: LinkOpening, onChoose: @escaping (MatchCandidate) -> Void
    ) {
        self.links = links
        self.gameTitle = gameTitle
        self.initialQuery = initialQuery
        self.search = search
        self.onChoose = onChoose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let heading = NSTextField(labelWithString: String(localized: "Find a match for \(gameTitle)"))
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail

        searchField.stringValue = initialQuery
        searchField.placeholderString = String(localized: "Game name")
        searchField.sendsWholeSearchString = true
        searchField.target = self
        searchField.action = #selector(runSearch)

        for (identifier, title, width) in [
            (Column.title, String(localized: "Name"), 330.0), (Column.detail, String(localized: "Details"), 170.0), (Column.source, String(localized: "Source"), 150.0),
        ] {
            let column = NSTableColumn(identifier: identifier)
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(useSelected)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        useButton.target = self
        useButton.action = #selector(useSelected)
        useButton.isEnabled = false
        viewOnlineButton.target = self
        viewOnlineButton.action = #selector(viewOnline)
        viewOnlineButton.isEnabled = false
        let footer = NSStackView(views: [statusLabel, NSView(), viewOnlineButton, cancel, useButton])
        footer.orientation = .horizontal

        let stack = NSStackView(views: [heading, searchField, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 460))
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: 720),
            root.heightAnchor.constraint(equalToConstant: 460),
            searchField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard running == nil else { return }
        view.window?.makeFirstResponder(searchField)
        runSearch()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        running?.cancel()
    }

    // MARK: - Searching

    @objc private func runSearch() {
        running?.cancel()
        results = []
        failures = []
        table.reloadData()
        updateSelectionState()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            statusLabel.stringValue = String(localized: "Type a name to search the sources.")
            return
        }
        statusLabel.stringValue = String(localized: "Searching…")
        let batches = search(query)
        running = Task { [weak self] in
            for await batch in batches {
                guard !Task.isCancelled else { return }
                self?.add(batch)
            }
            guard !Task.isCancelled else { return }
            self?.searchFinished()
        }
    }

    private func add(_ batch: MatchSearchBatch) {
        switch batch.outcome {
        case .found(let candidates):
            results += candidates
            table.reloadData()
        case .failed(let message):
            failures.append("\(batch.sourceName): \(message)")
        }
        statusLabel.stringValue = String(localized: "Searching… \(results.count) found")
    }

    private func searchFinished() {
        let found = results.isEmpty
            ? String(localized: "No source knows that name. Try fewer words.")
            : String(localized: "\(results.count) found. Double-click one to use it.")
        statusLabel.stringValue = ([found] + failures).joined(separator: "  ")
        statusLabel.toolTip = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    // MARK: - Choosing

    @objc private func useSelected() {
        guard results.indices.contains(table.selectedRow) else { return }
        onChoose(results[table.selectedRow])
        close()
    }

    /// Opens the selected entry's page, to check it before choosing.
    @objc private func viewOnline() {
        guard results.indices.contains(table.selectedRow), let link = results[table.selectedRow].link else { return }
        links.open(link)
    }

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    private func close() {
        running?.cancel()
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }

    private func updateSelectionState() {
        let selected = results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil
        useButton.isEnabled = selected != nil
        useButton.keyEquivalent = useButton.isEnabled ? "\r" : ""
        viewOnlineButton.isEnabled = selected?.link != nil
        viewOnlineButton.toolTip = selected?.link?.absoluteString
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier, results.indices.contains(row) else { return nil }
        let candidate = results[row]
        let text: String
        switch identifier {
        case Column.title: text = candidate.title
        case Column.detail: text = candidate.detail
        default: text = candidate.sourceName
        }
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField
            ?? Self.cell(identifier: identifier)
        cell.stringValue = text
        cell.toolTip = text
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateSelectionState()
    }

    private static func cell(identifier: NSUserInterfaceItemIdentifier) -> NSTextField {
        let cell = NSTextField(labelWithString: "")
        cell.identifier = identifier
        cell.lineBreakMode = .byTruncatingTail
        return cell
    }
}
