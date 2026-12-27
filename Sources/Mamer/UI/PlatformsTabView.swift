import AppKit

/// The window controller's concerns the Platforms tab delegates upward:
/// open panels and dirty-marking stay with the coordinator.
@MainActor
protocol PlatformsTabViewDelegate: AnyObject {
    func platformsTabMarkDirty()
    func platformsTabChooseExecutable(initialPath: String) -> String?
    func platformsTabChooseDirectories(message: String, startingAt path: String?) -> [URL]
}

/// Platforms tab: the platforms on the left; for the selected one, a Games
/// tab with its folders and an Emulator tab with what runs them. The draft
/// is read back by the window controller when building the saved config.
@MainActor
final class PlatformsTabView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: PlatformsTabViewDelegate?

    let draft = PlatformsDraft()
    let table = NSTableView()
    private(set) lazy var gamesView = PlatformGamesView(draft: draft) { [weak self] in self?.edited() }
    private(set) lazy var emulatorView = PlatformEmulatorView(draft: draft) { [weak self] in self?.edited() }
    let detailTabs = NSTabView()

    private let platformTitle = NSTextField(labelWithString: "")
    private let addButton = NSButton()
    private let removeButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        wire()
        layOut()
        reloadDetail()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows a config's platforms (window show, revert, save), keeping the
    /// selected one when it is still there.
    func load(config: AppConfig) {
        draft.load(platforms: config.platforms, emulators: config.emulators, picks: config.consoleEmulators)
        reloadAll()
    }

    // MARK: - Layout

    private func wire() {
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Platforms")
        for (column, title, width) in [
            (PlatformsDraft.Column.platform, "Platform", 125),
            (.emulator, "Emulator", 105),
            (.folders, "Folders", 50),
        ] {
            table.addTableColumn(PrefsLayout.makeColumn(identifier: column.rawValue, title: title, width: CGFloat(width)))
        }
        PrefsLayout.configureButton(addButton, title: "Add…", target: self, action: #selector(addPlatform(_:)))
        PrefsLayout.configureButton(removeButton, title: "Remove", target: self, action: #selector(removePlatform(_:)))

        let chooseDirectories: (String, String?) -> [URL] = { [weak self] message, path in
            self?.delegate?.platformsTabChooseDirectories(message: message, startingAt: path) ?? []
        }
        for section in [gamesView.games, gamesView.artwork, emulatorView.ownFolders, emulatorView.ownArtwork] {
            section.chooseDirectories = chooseDirectories
        }
        emulatorView.chooseExecutable = { [weak self] path in
            self?.delegate?.platformsTabChooseExecutable(initialPath: path)
        }
    }

    private func layOut() {
        let left = PrefsLayout.column()
        let scroll = PrefsLayout.makeScrollView(for: table)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        PrefsLayout.addFullWidth(scroll, to: left)
        left.addArrangedSubview(PrefsLayout.buttonRow([addButton, removeButton]))
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel("Changes apply after restarting Mamer."), to: left)

        platformTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        platformTitle.translatesAutoresizingMaskIntoConstraints = false
        detailTabs.translatesAutoresizingMaskIntoConstraints = false
        // See PreferencesWindowController: item views are laid out when added.
        detailTabs.frame = NSRect(x: 0, y: 0, width: 560, height: 440)
        for (label, view) in [("Games", gamesView as NSView), ("Emulator", emulatorView)] {
            let item = NSTabViewItem(identifier: label)
            item.label = label
            item.view = VerticalScrollContainer(content: view)
            detailTabs.addTabViewItem(item)
        }

        addSubview(left)
        addSubview(platformTitle)
        addSubview(detailTabs)
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            left.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            left.widthAnchor.constraint(equalToConstant: 310),

            platformTitle.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            platformTitle.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 18),
            platformTitle.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

            detailTabs.topAnchor.constraint(equalTo: platformTitle.bottomAnchor, constant: 8),
            detailTabs.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 16),
            detailTabs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            detailTabs.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
    }

    // MARK: - Showing the draft

    private func reloadAll() {
        table.reloadData()
        if let row = draft.selectedIndex {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        reloadDetail()
    }

    private func reloadDetail() {
        platformTitle.stringValue = draft.selectedPlatform?.console.title ?? "No platform selected"
        removeButton.isEnabled = draft.selectedPlatform != nil
        gamesView.reload(enabled: draft.selectedPlatform != nil)
        emulatorView.reload()
    }

    /// An emulator's name or a pick can show in any row.
    private func edited() {
        table.reloadData(
            forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows),
            columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns)
        )
        delegate?.platformsTabMarkDirty()
    }

    // MARK: - Actions

    /// Stores an edit in progress in the detail pane while the platform it
    /// belongs to is still selected.
    private func commitDetailEdits() {
        guard let editor = window?.firstResponder as? NSText,
              let view = editor.delegate as? NSView, view.isDescendant(of: detailTabs) else { return }
        window?.makeFirstResponder(table)
    }

    @objc private func addPlatform(_ sender: NSButton) {
        commitDetailEdits()
        guard let name = AddPlatformSheet().runModal(consoles: draft.addableConsoles),
              draft.addPlatform(name) else { return }
        reloadAll()
        delegate?.platformsTabMarkDirty()
    }

    @objc private func removePlatform(_ sender: NSButton) {
        commitDetailEdits()
        guard draft.removeSelectedPlatform() else { return }
        reloadAll()
        delegate?.platformsTabMarkDirty()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        draft.platforms.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        draft.value(row: row, column: tableColumn?.identifier.rawValue ?? "")
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        false
    }

    func selectionShouldChange(in tableView: NSTableView) -> Bool {
        commitDetailEdits()
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        draft.select(row: table.selectedRow)
        reloadDetail()
    }
}
