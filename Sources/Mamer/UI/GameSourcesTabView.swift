import AppKit

/// The window controller's concerns the Game Sources tab delegates upward:
/// alerts, open panels, and dirty-marking stay with the coordinator.
@MainActor
protocol GameSourcesTabViewDelegate: AnyObject {
    func sourcesTabMarkDirty()
    func sourcesTabConfirmExecutableBeforeAdd(_ path: String) -> Bool
    func sourcesTabConfirmDuplicateBackend(_ backendID: String) -> Bool
    func sourcesTabChooseExecutable(initialPath: String) -> String?
    func sourcesTabChooseDirectories(message: String, startingAt path: String?) -> [URL]
    func sourcesTabPresentAlert(title: String, message: String, style: NSAlert.Style)
}

/// Game Sources tab: the emulator table plus per-emulator media/artwork
/// directories and launch arguments. Owns its tables, fields and editing;
/// the draft emulator list lives here and the window controller reads it
/// back when building the saved config.
@MainActor
final class GameSourcesTabView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    weak var delegate: GameSourcesTabViewDelegate?

    private(set) var emulators: [EmulatorConfig] = []
    private(set) var selectedEmulatorIndex: Int?
    private var isApplyingProgrammaticValues = false

    private let emulatorTable = NSTableView()
    private let mediaTable = NSTableView()
    private let artworkTable = NSTableView()
    private let displayNameField = NSTextField()
    private let executableField = NSTextField()
    private let extraArgsField = NSTextField()
    private let lightgunArgsField = NSTextField()
    private let addEmulatorButton = NSButton()
    private let removeEmulatorButton = NSButton()
    private let browseExecutableButton = NSButton()
    private let addMediaDirectoryButton = NSButton()
    private let removeMediaDirectoryButton = NSButton()
    private let addArtworkDirectoryButton = NSButton()
    private let removeArtworkDirectoryButton = NSButton()
    private var detailControls: [NSControl] = []

    /// Add-source alert controls, valid only while the modal alert is running.
    private weak var addNameField: NSTextField?
    private weak var addExecutableField: NSTextField?

    // MARK: - Loading

    /// Replaces the draft emulator list (window show/revert).
    func setEmulators(_ emulators: [EmulatorConfig]) {
        isApplyingProgrammaticValues = true
        self.emulators = emulators
        reloadEmulatorTable(selecting: emulators.isEmpty ? nil : 0)
        isApplyingProgrammaticValues = false
    }

    // MARK: - Layout

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]

        configureEmulatorTable()
        configureMediaTable()
        configureArtworkTable()
        PrefsLayout.configureField(displayNameField, delegate: self)
        PrefsLayout.configureField(executableField, placeholder: "/path/to/emulator", delegate: self)
        PrefsLayout.configureField(extraArgsField, placeholder: "-artwork_crop -fallback_artwork mamer-fallback", delegate: self)
        PrefsLayout.configureField(lightgunArgsField, placeholder: "-lightgun", delegate: self)
        PrefsLayout.configureButton(addEmulatorButton, title: "Add…", target: self, action: #selector(addEmulator(_:)))
        PrefsLayout.configureButton(removeEmulatorButton, title: "Remove", target: self, action: #selector(removeEmulator(_:)))
        PrefsLayout.configureButton(browseExecutableButton, title: "Browse…", target: self, action: #selector(browseExecutable(_:)))
        PrefsLayout.configureButton(addMediaDirectoryButton, title: "Add Directory…", target: self, action: #selector(addMediaDirectory(_:)))
        PrefsLayout.configureButton(removeMediaDirectoryButton, title: "Remove", target: self, action: #selector(removeMediaDirectory(_:)))
        PrefsLayout.configureButton(addArtworkDirectoryButton, title: "Add Directory…", target: self, action: #selector(addArtworkDirectory(_:)))
        PrefsLayout.configureButton(removeArtworkDirectoryButton, title: "Remove", target: self, action: #selector(removeArtworkDirectory(_:)))

        let emulatorScroll = PrefsLayout.makeScrollView(for: emulatorTable)
        emulatorScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        emulatorScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        let emulatorButtons = NSStackView(views: [addEmulatorButton, removeEmulatorButton])
        emulatorButtons.orientation = .horizontal
        emulatorButtons.alignment = .centerY
        emulatorButtons.spacing = 8
        emulatorButtons.translatesAutoresizingMaskIntoConstraints = false

        let left = NSStackView()
        left.orientation = .vertical
        left.alignment = .leading
        left.distribution = .fill
        left.spacing = 8
        left.translatesAutoresizingMaskIntoConstraints = false
        left.addArrangedSubview(PrefsLayout.sectionLabel("Emulators"))
        PrefsLayout.addFullWidth(emulatorScroll, to: left)
        left.addArrangedSubview(emulatorButtons)
        let restartHint = NSTextField(wrappingLabelWithString: "Source and executable changes apply after restarting Mamer. Saving still writes the config and rescans the current library.")
        restartHint.font = .systemFont(ofSize: 11)
        restartHint.textColor = .secondaryLabelColor
        restartHint.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(restartHint, to: left)

        let mediaHeading = PrefsLayout.sectionLabel("Media directories")
        let mediaScroll = PrefsLayout.makeScrollView(for: mediaTable)
        mediaScroll.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let mediaButtons = NSStackView(views: [addMediaDirectoryButton, removeMediaDirectoryButton])
        mediaButtons.orientation = .horizontal
        mediaButtons.alignment = .centerY
        mediaButtons.spacing = 8
        mediaButtons.translatesAutoresizingMaskIntoConstraints = false
        let mediaHint = NSTextField(wrappingLabelWithString: "Double-click the Group cell to edit the system hint. Removing a directory only removes it from the config; files on disk are untouched.")
        mediaHint.font = .systemFont(ofSize: 11)
        mediaHint.textColor = .secondaryLabelColor
        mediaHint.translatesAutoresizingMaskIntoConstraints = false

        let artworkHeading = PrefsLayout.sectionLabel("Artwork directories")
        let artworkScroll = PrefsLayout.makeScrollView(for: artworkTable)
        artworkScroll.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let artworkButtons = NSStackView(views: [addArtworkDirectoryButton, removeArtworkDirectoryButton])
        artworkButtons.orientation = .horizontal
        artworkButtons.alignment = .centerY
        artworkButtons.spacing = 8
        artworkButtons.translatesAutoresizingMaskIntoConstraints = false

        let displayNameRow = PrefsLayout.labeledRow("Display name", controls: [displayNameField])
        let executableRow = PrefsLayout.labeledRow("Executable", controls: [executableField, browseExecutableButton])
        let extraArgsRow = PrefsLayout.labeledRow("Extra args", controls: [extraArgsField])
        let lightgunArgsRow = PrefsLayout.labeledRow("Light gun args", controls: [lightgunArgsField])

        let detail = NSStackView()
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = 8
        detail.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(displayNameRow, to: detail)
        PrefsLayout.addFullWidth(executableRow, to: detail)
        PrefsLayout.addFullWidth(mediaHeading, to: detail)
        PrefsLayout.addFullWidth(mediaScroll, to: detail)
        detail.addArrangedSubview(mediaButtons)
        PrefsLayout.addFullWidth(mediaHint, to: detail)
        PrefsLayout.addFullWidth(artworkHeading, to: detail)
        PrefsLayout.addFullWidth(artworkScroll, to: detail)
        detail.addArrangedSubview(artworkButtons)
        PrefsLayout.addFullWidth(extraArgsRow, to: detail)
        PrefsLayout.addFullWidth(lightgunArgsRow, to: detail)

        addSubview(left)
        addSubview(detail)
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            left.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            left.widthAnchor.constraint(equalToConstant: 340),

            detail.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            detail.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 16),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            detail.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])

        detailControls = [
            displayNameField,
            executableField,
            browseExecutableButton,
            mediaTable,
            addMediaDirectoryButton,
            removeMediaDirectoryButton,
            artworkTable,
            addArtworkDirectoryButton,
            removeArtworkDirectoryButton,
            extraArgsField,
            lightgunArgsField,
        ]
        reloadDetail()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func configureEmulatorTable() {
        emulatorTable.delegate = self
        emulatorTable.dataSource = self
        emulatorTable.usesAlternatingRowBackgroundColors = true
        emulatorTable.allowsMultipleSelection = false
        emulatorTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        emulatorTable.addTableColumn(PrefsLayout.makeColumn(identifier: "name", title: "Name", width: 105))
        emulatorTable.addTableColumn(PrefsLayout.makeColumn(identifier: "backend", title: "Backend", width: 70))
        emulatorTable.addTableColumn(PrefsLayout.makeColumn(identifier: "executable", title: "Executable", width: 125))
        emulatorTable.addTableColumn(PrefsLayout.makeColumn(identifier: "media", title: "Media", width: 45))
    }

    private func configureMediaTable() {
        mediaTable.delegate = self
        mediaTable.dataSource = self
        mediaTable.usesAlternatingRowBackgroundColors = true
        mediaTable.allowsMultipleSelection = false
        mediaTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        mediaTable.target = self
        mediaTable.doubleAction = #selector(beginEditingMediaGroup(_:))
        let pathColumn = PrefsLayout.makeColumn(identifier: "path", title: "Path", width: 360)
        pathColumn.isEditable = false
        let groupColumn = PrefsLayout.makeColumn(identifier: "group", title: "Group", width: 110)
        groupColumn.isEditable = true
        mediaTable.addTableColumn(pathColumn)
        mediaTable.addTableColumn(groupColumn)
    }

    private func configureArtworkTable() {
        artworkTable.delegate = self
        artworkTable.dataSource = self
        artworkTable.usesAlternatingRowBackgroundColors = true
        artworkTable.allowsMultipleSelection = false
        artworkTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = PrefsLayout.makeColumn(identifier: "path", title: "Path", width: 420)
        column.isEditable = false
        artworkTable.addTableColumn(column)
    }

    // MARK: - Table reload

    private func reloadEmulatorTable(selecting index: Int?) {
        emulatorTable.reloadData()
        if let index, emulators.indices.contains(index) {
            selectedEmulatorIndex = index
            emulatorTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else if let first = emulators.indices.first {
            selectedEmulatorIndex = first
            emulatorTable.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
        } else {
            selectedEmulatorIndex = nil
        }
        mediaTable.reloadData()
        artworkTable.reloadData()
        reloadDetail()
    }

    private func reloadDetail() {
        let hasSelection = selectedEmulatorIndex != nil
        for control in detailControls {
            control.isEnabled = hasSelection
        }
        guard let index = selectedEmulatorIndex else {
            displayNameField.stringValue = ""
            executableField.stringValue = ""
            extraArgsField.stringValue = ""
            lightgunArgsField.stringValue = ""
            mediaTable.reloadData()
            artworkTable.reloadData()
            updateButtonStates()
            return
        }
        let emulator = emulators[index]
        isApplyingProgrammaticValues = true
        displayNameField.stringValue = emulator.displayName
        executableField.stringValue = emulator.executable
        extraArgsField.stringValue = PreferencesModel.formatArguments(emulator.extraArgs)
        lightgunArgsField.stringValue = PreferencesModel.formatArguments(emulator.lightgunExtraArgs)
        isApplyingProgrammaticValues = false
        mediaTable.reloadData()
        artworkTable.reloadData()
        updateButtonStates()
    }

    private func updateButtonStates() {
        let hasEmulator = selectedEmulatorIndex != nil
        let mediaRow = mediaTable.selectedRow
        let artworkRow = artworkTable.selectedRow
        removeEmulatorButton.isEnabled = hasEmulator
        removeMediaDirectoryButton.isEnabled = hasEmulator
            && mediaRow >= 0
            && mediaRow < numberOfRows(in: mediaTable)
        removeArtworkDirectoryButton.isEnabled = hasEmulator
            && artworkRow >= 0
            && artworkRow < numberOfRows(in: artworkTable)
    }

    // MARK: - Emulator actions

    @objc private func addEmulator(_ sender: NSButton) {
        let backends = EmulatorProviderFactory.backendIDs
        guard !backends.isEmpty else {
            delegate?.sourcesTabPresentAlert(title: "No emulator backends", message: "No backends are registered in EmulatorProviderFactory.", style: .warning)
            return
        }

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 100))
        func rowLabel(_ text: String, y: CGFloat) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.frame = NSRect(x: 0, y: y + 3, width: 80, height: 18)
            label.alignment = .right
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            return label
        }

        let backendPopup = NSPopUpButton(frame: NSRect(x: 88, y: 70, width: 320, height: 26), pullsDown: false)
        backendPopup.addItems(withTitles: backends)
        backendPopup.target = self
        backendPopup.action = #selector(addBackendChanged(_:))

        let nameField = NSTextField(frame: NSRect(x: 88, y: 40, width: 320, height: 24))
        nameField.stringValue = PreferencesModel.backendDisplayName(backends[0])
        let executableField = NSTextField(frame: NSRect(x: 88, y: 8, width: 240, height: 24))
        executableField.placeholderString = "/path/to/emulator"

        let browseExecutableButton = NSButton(
            title: "Browse…",
            target: self,
            action: #selector(browseAddExecutable(_:))
        )
        browseExecutableButton.bezelStyle = .rounded
        browseExecutableButton.frame = NSRect(x: 334, y: 6, width: 76, height: 24)

        accessory.addSubview(rowLabel("Backend:", y: 70))
        accessory.addSubview(backendPopup)
        accessory.addSubview(rowLabel("Name:", y: 40))
        accessory.addSubview(nameField)
        accessory.addSubview(rowLabel("Executable:", y: 8))
        accessory.addSubview(executableField)
        accessory.addSubview(browseExecutableButton)

        addNameField = nameField
        addExecutableField = executableField
        defer {
            addNameField = nil
            addExecutableField = nil
        }

        let alert = NSAlert()
        alert.messageText = "Add Game Source"
        alert.informativeText = "Choose a backend and optionally set its name and executable now."
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let backendID = backendPopup.titleOfSelectedItem ?? backends[0]
        let executable = PreferencesModel.expandPath(
            executableField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let displayName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard delegate?.sourcesTabConfirmExecutableBeforeAdd(executable) == true else { return }
        guard delegate?.sourcesTabConfirmDuplicateBackend(backendID) == true else { return }

        let emulator = EmulatorConfig(
            id: backendID,
            displayName: displayName.isEmpty ? PreferencesModel.backendDisplayName(backendID) : displayName,
            executable: executable
        )
        emulators.append(emulator)
        reloadEmulatorTable(selecting: emulators.count - 1)
        delegate?.sourcesTabMarkDirty()
    }

    @objc private func addBackendChanged(_ sender: NSPopUpButton) {
        guard let backendID = sender.titleOfSelectedItem else { return }
        addNameField?.stringValue = PreferencesModel.backendDisplayName(backendID)
    }

    @objc private func browseAddExecutable(_ sender: NSButton) {
        guard let path = delegate?.sourcesTabChooseExecutable(initialPath: addExecutableField?.stringValue ?? "") else { return }
        addExecutableField?.stringValue = path
    }

    @objc private func removeEmulator(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex else { return }
        let removed = emulators.remove(at: index)
        let next = emulators.isEmpty ? nil : min(index, emulators.count - 1)
        reloadEmulatorTable(selecting: next)
        delegate?.sourcesTabMarkDirty()
        NSLog("Preferences: removed %@; media and artwork directories were not deleted", removed.id)
    }

    // MARK: - Directory actions

    @objc private func browseExecutable(_ sender: NSButton) {
        guard selectedEmulatorIndex != nil else { return }
        guard let path = delegate?.sourcesTabChooseExecutable(initialPath: executableField.stringValue) else { return }
        executableField.stringValue = path
        updateSelectedEmulator { $0.executable = path }
        delegate?.sourcesTabMarkDirty()
    }

    @objc private func addMediaDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex else { return }
        let start = emulators[index].mediaDirectories.last?.path
        let urls = delegate?.sourcesTabChooseDirectories(message: "Choose media directories", startingAt: start) ?? []
        guard !urls.isEmpty else { return }
        for url in urls {
            emulators[index].mediaDirectories.append(MediaDirectoryConfig(path: url.path, group: nil))
        }
        mediaTable.reloadData()
        mediaTable.selectRowIndexes(
            IndexSet(integer: emulators[index].mediaDirectories.count - 1),
            byExtendingSelection: false
        )
        delegate?.sourcesTabMarkDirty()
        updateButtonStates()
    }

    @objc private func removeMediaDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex,
              mediaTable.selectedRow >= 0,
              emulators[index].mediaDirectories.indices.contains(mediaTable.selectedRow) else { return }
        emulators[index].mediaDirectories.remove(at: mediaTable.selectedRow)
        mediaTable.reloadData()
        delegate?.sourcesTabMarkDirty()
        updateButtonStates()
    }

    /// Double-clicking a media row starts editing the Group hint cell.
    @objc private func beginEditingMediaGroup(_ sender: Any?) {
        guard mediaTable.selectedRow >= 0,
              let groupColumn = mediaTable.tableColumns.firstIndex(where: { $0.identifier.rawValue == "group" }) else {
            return
        }
        mediaTable.editColumn(groupColumn, row: mediaTable.selectedRow, with: nil, select: true)
    }

    @objc private func addArtworkDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex else { return }
        let start = emulators[index].artworkDirectories.last
        let urls = delegate?.sourcesTabChooseDirectories(message: "Choose artwork directories", startingAt: start) ?? []
        guard !urls.isEmpty else { return }
        emulators[index].artworkDirectories.append(contentsOf: urls.map(\.path))
        artworkTable.reloadData()
        artworkTable.selectRowIndexes(
            IndexSet(integer: emulators[index].artworkDirectories.count - 1),
            byExtendingSelection: false
        )
        delegate?.sourcesTabMarkDirty()
        updateButtonStates()
    }

    @objc private func removeArtworkDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex,
              artworkTable.selectedRow >= 0,
              emulators[index].artworkDirectories.indices.contains(artworkTable.selectedRow) else { return }
        emulators[index].artworkDirectories.remove(at: artworkTable.selectedRow)
        artworkTable.reloadData()
        delegate?.sourcesTabMarkDirty()
        updateButtonStates()
    }

    // MARK: - Live editing

    private func updateSelectedEmulator(_ mutate: (inout EmulatorConfig) -> Void) {
        guard let index = selectedEmulatorIndex else { return }
        mutate(&emulators[index])
        let rows = IndexSet(integer: index)
        let columns = IndexSet(integersIn: 0..<emulatorTable.numberOfColumns)
        emulatorTable.reloadData(forRowIndexes: rows, columnIndexes: columns)
    }

    private func handleFieldChange(_ field: NSTextField) {
        if field === displayNameField {
            updateSelectedEmulator { $0.displayName = field.stringValue }
        } else if field === executableField {
            updateSelectedEmulator { $0.executable = field.stringValue }
        } else if field === extraArgsField {
            updateSelectedEmulator { $0.extraArgs = PreferencesModel.parseArguments(field.stringValue) }
        } else if field === lightgunArgsField {
            updateSelectedEmulator { $0.lightgunExtraArgs = PreferencesModel.parseArguments(field.stringValue) }
        }
        delegate?.sourcesTabMarkDirty()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        handleFieldChange(field)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        if field === executableField {
            let expanded = PreferencesModel.expandPath(field.stringValue)
            if !expanded.isEmpty, expanded != field.stringValue {
                field.stringValue = expanded
                updateSelectedEmulator { $0.executable = expanded }
            }
        }
        delegate?.sourcesTabMarkDirty()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === emulatorTable {
            return emulators.count
        }
        guard let index = selectedEmulatorIndex else { return 0 }
        if tableView === mediaTable {
            return emulators[index].mediaDirectories.count
        }
        if tableView === artworkTable {
            return emulators[index].artworkDirectories.count
        }
        return 0
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let column = tableColumn?.identifier.rawValue ?? ""
        if tableView === emulatorTable {
            guard emulators.indices.contains(row) else { return nil }
            let emulator = emulators[row]
            switch column {
            case "name": return emulator.displayName
            case "backend": return emulator.id
            case "executable": return emulator.executable
            case "media": return String(emulator.mediaDirectories.count)
            default: return nil
            }
        }
        guard let index = selectedEmulatorIndex else { return nil }
        if tableView === mediaTable {
            guard emulators[index].mediaDirectories.indices.contains(row) else { return nil }
            let directory = emulators[index].mediaDirectories[row]
            return column == "group" ? (directory.group ?? "") : directory.path
        }
        if tableView === artworkTable {
            guard emulators[index].artworkDirectories.indices.contains(row) else { return nil }
            return emulators[index].artworkDirectories[row]
        }
        return nil
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard tableView === mediaTable,
              tableColumn?.identifier.rawValue == "group",
              let index = selectedEmulatorIndex,
              emulators[index].mediaDirectories.indices.contains(row) else { return }
        let text = (object as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        emulators[index].mediaDirectories[row].group = (text?.isEmpty ?? true) ? nil : text
        delegate?.sourcesTabMarkDirty()
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        tableView === mediaTable && tableColumn?.identifier.rawValue == "group"
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView else { return }
        if table === emulatorTable {
            selectedEmulatorIndex = emulators.indices.contains(table.selectedRow) ? table.selectedRow : nil
            reloadDetail()
        }
        updateButtonStates()
    }
}
