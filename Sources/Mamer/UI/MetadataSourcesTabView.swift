import AppKit

/// The window controller's concern the Metadata Sources tab delegates
/// upward.
@MainActor
protocol MetadataSourcesTabViewDelegate: AnyObject {
    func metadataSourcesTabChanged()
}

/// Metadata Sources tab: the artwork and info sources in priority order.
/// The user reorders them, switches them off, picks the platforms each
/// one is used for and signs in to the ones that need an account. Lists whatever the injected descriptors name, so a new
/// source shows up here without touching this view.
@MainActor
final class MetadataSourcesTabView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: MetadataSourcesTabViewDelegate?

    private let descriptors: [AgentDescriptor]
    /// What the consoles are called.
    var consoleNames: ConsoleNames {
        didSet {
            guard consoleNames != oldValue else { return }
            list = MetadataSourceList(descriptors: namedDescriptors, settings: list.settings)
            reload()
        }
    }
    private let accounts: MetadataAccounts
    private let accountView: MetadataAccountView
    private var list: MetadataSourceList
    private let table = NSTableView()
    private let moveUpButton = NSButton()
    private let moveDownButton = NSButton()
    private let platformsLabel = PrefsLayout.sectionLabel(String(localized: "Platforms"))
    private let platformsGrid = NSStackView()
    /// Console key per platform checkbox of the selected source.
    private var platformKeys: [NSButton: String] = [:]

    private enum Column {
        static let enabled = NSUserInterfaceItemIdentifier("enabled")
        static let priority = NSUserInterfaceItemIdentifier("priority")
        static let source = NSUserInterfaceItemIdentifier("source")
        static let provides = NSUserInterfaceItemIdentifier("provides")
        static let platforms = NSUserInterfaceItemIdentifier("platforms")
    }

    private static let platformColumns = 4

    init(
        descriptors: [AgentDescriptor], accounts: MetadataAccounts, links: LinkOpening, consoleNames: ConsoleNames = .standard
    ) {
        self.consoleNames = consoleNames
        self.descriptors = descriptors
        self.accounts = accounts
        accountView = MetadataAccountView(accounts: accounts, links: links)
        list = MetadataSourceList(descriptors: descriptors, settings: MetadataAgentSettings())
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        buildTable()

        PrefsLayout.configureButton(moveUpButton, title: String(localized: "Move Up"), target: self, action: #selector(raisePriority(_:)))
        PrefsLayout.configureButton(moveDownButton, title: String(localized: "Move Down"), target: self, action: #selector(lowerPriority(_:)))
        let buttons = NSStackView(views: [moveUpButton, moveDownButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let note = NSTextField(wrappingLabelWithString: String(localized: "Sources are asked from the top down; the first one that has an image for a game wins, and game details take each field from the highest source that has it. Images in your own artwork folders, and choices made in a game's Get Info panel, always come first. Library > Fetch Metadata applies changes to games still missing a match or an image; hold Shift for Fetch All Metadata, which asks again about every game."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        platformsGrid.orientation = .vertical
        platformsGrid.alignment = .leading
        platformsGrid.spacing = 6

        let scroll = PrefsLayout.makeScrollView(for: table)
        scroll.heightAnchor.constraint(equalToConstant: 150).isActive = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Sources, highest priority first")), to: stack)
        PrefsLayout.addFullWidth(scroll, to: stack)
        stack.addArrangedSubview(buttons)
        PrefsLayout.addFullWidth(note, to: stack)
        // The account comes before the platforms: a source that needs a
        // sign-in is of no use until then.
        PrefsLayout.addFullWidth(accountView, to: stack)
        PrefsLayout.addFullWidth(platformsLabel, to: stack)
        PrefsLayout.addFullWidth(platformsGrid, to: stack)
        accountView.onChange = { [weak self] in
            self?.reloadSourceNames()
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])
        selectionChanged()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func buildTable() {
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        let enabled = NSTableColumn(identifier: Column.enabled)
        enabled.title = String(localized: "On")
        enabled.width = 30
        let checkbox = NSButtonCell()
        checkbox.setButtonType(.switch)
        checkbox.title = ""
        enabled.dataCell = checkbox
        table.addTableColumn(enabled)

        for (identifier, title, width) in [
            (Column.priority, "#", 24.0), (Column.source, String(localized: "Source"), 260.0),
            (Column.provides, String(localized: "Provides"), 110.0), (Column.platforms, String(localized: "Platforms"), 440.0),
        ] {
            let column = NSTableColumn(identifier: identifier)
            column.title = title
            column.width = width
            column.isEditable = false
            table.addTableColumn(column)
        }
    }

    // MARK: - Loading and values

    func load(config: AppConfig) {
        list = MetadataSourceList(descriptors: namedDescriptors, settings: config.metadataAgents)
        table.reloadData()
        selectionChanged()
    }

    private var namedDescriptors: [AgentDescriptor] { descriptors.map { $0.named(by: consoleNames) } }

    /// Shows the list anew with the same source selected.
    private func reload() {
        let selected = table.selectedRowIndexes
        table.reloadData()
        table.selectRowIndexes(selected, byExtendingSelection: false)
        selectionChanged()
    }

    /// The tab's values as the controls hold them.
    var draft: MetadataAgentSettings {
        list.settings
    }

    /// The source column flags sources still waiting for a sign-in.
    private func reloadSourceNames() {
        let column = table.column(withIdentifier: Column.source)
        guard column >= 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<list.rows.count), columnIndexes: IndexSet(integer: column))
    }

    // MARK: - Actions

    @objc private func raisePriority(_ sender: NSButton) {
        moveSelection(by: -1)
    }

    @objc private func lowerPriority(_ sender: NSButton) {
        moveSelection(by: 1)
    }

    private func moveSelection(by offset: Int) {
        guard let moved = list.move(row: table.selectedRow, by: offset) else { return }
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: moved), byExtendingSelection: false)
        delegate?.metadataSourcesTabChanged()
    }

    @objc private func platformToggled(_ sender: NSButton) {
        guard let key = platformKeys[sender] else { return }
        let row = table.selectedRow
        list.setPlatform(key, used: sender.state == .on, row: row)
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        delegate?.metadataSourcesTabChanged()
    }

    /// Updates the move buttons and rebuilds the platform checkboxes for
    /// the selected source.
    private func selectionChanged() {
        let row = table.selectedRow
        moveUpButton.isEnabled = row > 0
        moveDownButton.isEnabled = row >= 0 && row < list.rows.count - 1

        platformKeys = [:]
        for view in platformsGrid.arrangedSubviews {
            platformsGrid.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard list.rows.indices.contains(row) else {
            platformsLabel.stringValue = String(localized: "Select a source to choose its platforms")
            accountView.show(nil)
            return
        }
        let source = list.rows[row]
        accountView.show(source.descriptor)
        platformsLabel.stringValue = String(localized: "Use \(source.descriptor.displayName) for")
        let platforms = source.descriptor.platforms
        for start in stride(from: 0, to: platforms.count, by: Self.platformColumns) {
            let buttons = platforms[start..<min(start + Self.platformColumns, platforms.count)].map { platform in
                let button = NSButton(checkboxWithTitle: platform.title, target: self, action: #selector(platformToggled(_:)))
                button.state = source.excludedPlatforms.contains(platform.key) ? .off : .on
                button.widthAnchor.constraint(equalToConstant: 200).isActive = true
                platformKeys[button] = platform.key
                return button
            }
            let line = NSStackView(views: buttons)
            line.orientation = .horizontal
            line.spacing = 8
            platformsGrid.addArrangedSubview(line)
        }
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        list.rows.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard list.rows.indices.contains(row) else { return nil }
        let source = list.rows[row]
        switch tableColumn?.identifier {
        case Column.enabled: return source.enabled ? NSControl.StateValue.on.rawValue : NSControl.StateValue.off.rawValue
        case Column.priority: return row + 1
        case Column.source:
            return MetadataAccountPresentation.sourceTitle(
                source.descriptor,
                signedIn: accounts.isSignedIn(agentID: source.descriptor.id)
            )
        case Column.provides: return source.descriptor.provides.joined(separator: ", ")
        case Column.platforms: return source.platformSummary
        default: return nil
        }
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard tableColumn?.identifier == Column.enabled, let state = object as? Int else { return }
        list.setEnabled(state == NSControl.StateValue.on.rawValue, row: row)
        delegate?.metadataSourcesTabChanged()
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        tableColumn?.identifier == Column.enabled
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectionChanged()
    }
}
