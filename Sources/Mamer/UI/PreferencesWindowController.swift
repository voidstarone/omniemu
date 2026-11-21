import AppKit

/// Programmatic AppKit preferences window. It keeps an in-memory draft of the
/// emulator list so Add/Remove and table editing can be undone until the user
/// presses Apply & Save (or confirms Save when closing a dirty window).
@MainActor
final class PreferencesWindowController: NSWindowController {
    private let onApply: @MainActor (AppConfig) -> Void

    private var savedConfig: AppConfig
    private var draftEmulators: [EmulatorConfig]
    private var isDirty = false
    private var isApplyingProgrammaticValues = false

    // Game sources.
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

    // Directories.
    private let supportDirectoryField = NSTextField()
    private let cacheDirectoryField = NSTextField()
    private let configPathSummaryLabel = NSTextField(wrappingLabelWithString: "")

    // Features.
    private let recoilEnabledButton = NSButton()
    private let recoilHostField = NSTextField()
    private let recoilPortField = NSTextField()
    private let sindenEnabledButton = NSButton()
    private let sindenThicknessField = NSTextField()
    private let downloadArtworkButton = NSButton()
    private let cabinetScreenField = NSTextField()

    // Footer.
    private let saveStatusLabel = NSTextField(labelWithString: "")

    // Add-source alert controls, valid only while the modal alert is running.
    private weak var addNameField: NSTextField?
    private weak var addExecutableField: NSTextField?

    private var selectedEmulatorIndex: Int? {
        let row = emulatorTable.selectedRow
        return draftEmulators.indices.contains(row) ? row : nil
    }

    init(config: AppConfig, onApply: @escaping @MainActor (AppConfig) -> Void) {
        self.savedConfig = config
        self.draftEmulators = config.emulators
        self.onApply = onApply

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mamer Preferences"
        window.minSize = NSSize(width: 860, height: 640)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
        loadFromSavedConfig()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows the singleton window. When it was closed, the draft is reloaded
    /// from the current app config so discarded edits do not reappear.
    func show(config: AppConfig) {
        savedConfig = config
        if window?.isVisible != true {
            loadFromSavedConfig()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Layout

    private func buildContent() {
        guard let window else { return }

        let tabView = NSTabView()
        tabView.translatesAutoresizingMaskIntoConstraints = false

        let sourcesItem = NSTabViewItem(identifier: "sources")
        sourcesItem.label = "Game Sources"
        sourcesItem.view = buildGameSourcesView()
        tabView.addTabViewItem(sourcesItem)

        let directoriesItem = NSTabViewItem(identifier: "directories")
        directoriesItem.label = "Directories"
        directoriesItem.view = buildDirectoriesView()
        tabView.addTabViewItem(directoriesItem)

        let featuresItem = NSTabViewItem(identifier: "features")
        featuresItem.label = "Features"
        featuresItem.view = buildFeaturesView()
        tabView.addTabViewItem(featuresItem)

        let footer = buildFooter()

        let container = NSView()
        container.addSubview(tabView)
        container.addSubview(footer)
        NSLayoutConstraint.activate([
            tabView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            tabView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 52),
        ])
        window.contentView = container
    }

    private func buildFooter() -> NSView {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(separator)

        saveStatusLabel.font = .systemFont(ofSize: 11)
        saveStatusLabel.textColor = .secondaryLabelColor
        saveStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(saveStatusLabel)

        let revertButton = NSButton(title: "Revert", target: self, action: #selector(revertClicked(_:)))
        revertButton.bezelStyle = .rounded
        revertButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(revertButton)

        let saveButton = NSButton(title: "Apply & Save", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(saveButton)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: footer.topAnchor),
            separator.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            saveStatusLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            saveStatusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            saveStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: saveButton.leadingAnchor, constant: -12),

            saveButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            saveButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),

            revertButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
            revertButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])
        return footer
    }

    private func buildGameSourcesView() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]

        configureEmulatorTable()
        configureMediaTable()
        configureArtworkTable()
        configureField(displayNameField)
        configureField(executableField, placeholder: "/path/to/emulator")
        configureField(extraArgsField, placeholder: "-artwork_crop -fallback_artwork mamer-fallback")
        configureField(lightgunArgsField, placeholder: "-lightgun")
        configureButton(addEmulatorButton, title: "Add…", action: #selector(addEmulator(_:)))
        configureButton(removeEmulatorButton, title: "Remove", action: #selector(removeEmulator(_:)))
        configureButton(browseExecutableButton, title: "Browse…", action: #selector(browseExecutable(_:)))
        configureButton(addMediaDirectoryButton, title: "Add Directory…", action: #selector(addMediaDirectory(_:)))
        configureButton(removeMediaDirectoryButton, title: "Remove", action: #selector(removeMediaDirectory(_:)))
        configureButton(addArtworkDirectoryButton, title: "Add Directory…", action: #selector(addArtworkDirectory(_:)))
        configureButton(removeArtworkDirectoryButton, title: "Remove", action: #selector(removeArtworkDirectory(_:)))

        let emulatorScroll = makeScrollView(for: emulatorTable)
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
        left.addArrangedSubview(sectionLabel("Emulators"))
        addFullWidth(emulatorScroll, to: left)
        left.addArrangedSubview(emulatorButtons)
        let restartHint = NSTextField(wrappingLabelWithString: "Source and executable changes apply after restarting Mamer. Saving still writes the config and rescans the current library.")
        restartHint.font = .systemFont(ofSize: 11)
        restartHint.textColor = .secondaryLabelColor
        restartHint.translatesAutoresizingMaskIntoConstraints = false
        addFullWidth(restartHint, to: left)

        let mediaHeading = sectionLabel("Media directories")
        let mediaScroll = makeScrollView(for: mediaTable)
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

        let artworkHeading = sectionLabel("Artwork directories")
        let artworkScroll = makeScrollView(for: artworkTable)
        artworkScroll.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let artworkButtons = NSStackView(views: [addArtworkDirectoryButton, removeArtworkDirectoryButton])
        artworkButtons.orientation = .horizontal
        artworkButtons.alignment = .centerY
        artworkButtons.spacing = 8
        artworkButtons.translatesAutoresizingMaskIntoConstraints = false

        let displayNameRow = labeledRow("Display name", controls: [displayNameField])
        let executableRow = labeledRow("Executable", controls: [executableField, browseExecutableButton])
        let extraArgsRow = labeledRow("Extra args", controls: [extraArgsField])
        let lightgunArgsRow = labeledRow("Light gun args", controls: [lightgunArgsField])

        let detail = NSStackView()
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = 8
        detail.translatesAutoresizingMaskIntoConstraints = false
        addFullWidth(displayNameRow, to: detail)
        addFullWidth(executableRow, to: detail)
        addFullWidth(mediaHeading, to: detail)
        addFullWidth(mediaScroll, to: detail)
        detail.addArrangedSubview(mediaButtons)
        addFullWidth(mediaHint, to: detail)
        addFullWidth(artworkHeading, to: detail)
        addFullWidth(artworkScroll, to: detail)
        detail.addArrangedSubview(artworkButtons)
        addFullWidth(extraArgsRow, to: detail)
        addFullWidth(lightgunArgsRow, to: detail)

        root.addSubview(left)
        root.addSubview(detail)
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            left.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            left.widthAnchor.constraint(equalToConstant: 340),

            detail.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            detail.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 16),
            detail.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            detail.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16),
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
        return root
    }

    private func buildDirectoriesView() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]
        configureField(supportDirectoryField)
        configureField(cacheDirectoryField)

        let supportBrowse = NSButton(title: "Browse…", target: self, action: #selector(browseSupportDirectory(_:)))
        supportBrowse.bezelStyle = .rounded
        supportBrowse.translatesAutoresizingMaskIntoConstraints = false
        let cacheBrowse = NSButton(title: "Browse…", target: self, action: #selector(browseCacheDirectory(_:)))
        cacheBrowse.bezelStyle = .rounded
        cacheBrowse.translatesAutoresizingMaskIntoConstraints = false

        configPathSummaryLabel.font = .systemFont(ofSize: 11)
        configPathSummaryLabel.textColor = .secondaryLabelColor
        configPathSummaryLabel.isSelectable = true
        configPathSummaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let note = NSTextField(wrappingLabelWithString: "Mamer writes config.json and favorites.json to the support directory. Library scans are cached in the cache directory, and downloaded thumbnails land in the support directory's artwork folder.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        addFullWidth(sectionLabel("Storage locations"), to: stack)
        addFullWidth(labeledRow("Support directory", controls: [supportDirectoryField, supportBrowse]), to: stack)
        addFullWidth(labeledRow("Cache directory", controls: [cacheDirectoryField, cacheBrowse]), to: stack)
        addFullWidth(sectionLabel("Where files land"), to: stack)
        addFullWidth(configPathSummaryLabel, to: stack)
        addFullWidth(note, to: stack)

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16),
        ])
        return root
    }

    private func buildFeaturesView() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]
        configureField(recoilHostField, placeholder: "127.0.0.1")
        configureField(recoilPortField, placeholder: "8000")
        configureField(sindenThicknessField, placeholder: "0.02")
        configureField(cabinetScreenField, placeholder: "0")
        configureCheckbox(recoilEnabledButton, title: "Enable recoil feedback")
        configureCheckbox(sindenEnabledButton, title: "Enable Sinden border")
        configureCheckbox(downloadArtworkButton, title: "Download missing artwork")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let recoilNote = NSTextField(wrappingLabelWithString: "Connects to MAME's network output server and arms light guns during a game session.")
        recoilNote.font = .systemFont(ofSize: 11)
        recoilNote.textColor = .secondaryLabelColor
        recoilNote.translatesAutoresizingMaskIntoConstraints = false

        let sindenNote = NSTextField(wrappingLabelWithString: "Sinden mode: shows a white tracking border over light-gun games. Thickness is a fraction of the screen height (0.01–0.05 sensible).")
        sindenNote.font = .systemFont(ofSize: 11)
        sindenNote.textColor = .secondaryLabelColor
        sindenNote.translatesAutoresizingMaskIntoConstraints = false

        let recoilSeparator = NSBox()
        recoilSeparator.boxType = .separator
        recoilSeparator.translatesAutoresizingMaskIntoConstraints = false

        let librarySeparator = NSBox()
        librarySeparator.boxType = .separator
        librarySeparator.translatesAutoresizingMaskIntoConstraints = false

        addFullWidth(sectionLabel("Recoil feedback"), to: stack)
        addFullWidth(recoilEnabledButton, to: stack)
        addFullWidth(labeledRow("Host", controls: [recoilHostField]), to: stack)
        addFullWidth(labeledRow("Port", controls: [recoilPortField]), to: stack)
        addFullWidth(recoilNote, to: stack)
        addFullWidth(recoilSeparator, to: stack)
        addFullWidth(sectionLabel("Sinden border"), to: stack)
        addFullWidth(sindenEnabledButton, to: stack)
        addFullWidth(labeledRow("Thickness", controls: [sindenThicknessField]), to: stack)
        addFullWidth(sindenNote, to: stack)
        addFullWidth(librarySeparator, to: stack)
        addFullWidth(sectionLabel("Library"), to: stack)
        addFullWidth(downloadArtworkButton, to: stack)
        addFullWidth(labeledRow("Cabinet screen", controls: [cabinetScreenField]), to: stack)

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16),
        ])
        return root
    }

    // MARK: - Control setup helpers

    private func configureEmulatorTable() {
        emulatorTable.delegate = self
        emulatorTable.dataSource = self
        emulatorTable.usesAlternatingRowBackgroundColors = true
        emulatorTable.allowsMultipleSelection = false
        emulatorTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        emulatorTable.addTableColumn(makeColumn(identifier: "name", title: "Name", width: 105))
        emulatorTable.addTableColumn(makeColumn(identifier: "backend", title: "Backend", width: 70))
        emulatorTable.addTableColumn(makeColumn(identifier: "executable", title: "Executable", width: 125))
        emulatorTable.addTableColumn(makeColumn(identifier: "media", title: "Media", width: 45))
    }

    private func configureMediaTable() {
        mediaTable.delegate = self
        mediaTable.dataSource = self
        mediaTable.usesAlternatingRowBackgroundColors = true
        mediaTable.allowsMultipleSelection = false
        mediaTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        mediaTable.target = self
        mediaTable.doubleAction = #selector(beginEditingMediaGroup(_:))
        let pathColumn = makeColumn(identifier: "path", title: "Path", width: 360)
        pathColumn.isEditable = false
        let groupColumn = makeColumn(identifier: "group", title: "Group", width: 110)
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
        let column = makeColumn(identifier: "path", title: "Path", width: 420)
        column.isEditable = false
        artworkTable.addTableColumn(column)
    }

    private func makeColumn(identifier: String, title: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        return column
    }

    private func makeScrollView(for table: NSTableView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        table.frame = NSRect(x: 0, y: 0, width: 360, height: 180)
        table.autoresizingMask = [.width]
        scroll.documentView = table
        return scroll
    }

    private func configureField(_ field: NSTextField, placeholder: String = "") {
        field.placeholderString = placeholder
        field.delegate = self
        field.font = .systemFont(ofSize: 13)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func configureButton(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureCheckbox(_ button: NSButton, title: String) {
        button.setButtonType(.switch)
        button.title = title
        button.alignment = .left
        button.target = self
        button.action = #selector(featureToggled(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func labeledRow(_ title: String, controls: [NSView], labelWidth: CGFloat = 130) -> NSStackView {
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

    private func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Loading

    private func loadFromSavedConfig() {
        isApplyingProgrammaticValues = true
        draftEmulators = savedConfig.emulators

        supportDirectoryField.stringValue = savedConfig.paths.supportDirectory.path
        cacheDirectoryField.stringValue = savedConfig.paths.cacheDirectory.path

        let recoil = savedConfig.recoil ?? RecoilConfig(enabled: false)
        recoilEnabledButton.state = recoil.enabled ? .on : .off
        recoilHostField.stringValue = recoil.host
        recoilPortField.stringValue = String(recoil.port)

        let sinden = savedConfig.sindenBorder ?? SindenBorderConfig(enabled: false)
        sindenEnabledButton.state = sinden.enabled ? .on : .off
        sindenThicknessField.stringValue = String(sinden.borderThickness)

        downloadArtworkButton.state = savedConfig.downloadArtwork ? .on : .off
        cabinetScreenField.stringValue = String(savedConfig.cabinetScreenIndex)

        updateDirectorySummary()
        updateFeatureEnabledStates()
        reloadEmulatorTable(selecting: draftEmulators.isEmpty ? nil : 0)
        isApplyingProgrammaticValues = false
        setDirty(false)
    }

    private func reloadEmulatorTable(selecting index: Int?) {
        emulatorTable.reloadData()
        if let index, draftEmulators.indices.contains(index) {
            emulatorTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else if let first = draftEmulators.indices.first {
            emulatorTable.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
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
        let emulator = draftEmulators[index]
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

    private func updateFeatureEnabledStates() {
        let recoilOn = recoilEnabledButton.state == .on
        recoilHostField.isEnabled = recoilOn
        recoilPortField.isEnabled = recoilOn
        let sindenOn = sindenEnabledButton.state == .on
        sindenThicknessField.isEnabled = sindenOn
    }

    private func updateDirectorySummary() {
        let supportPath = PreferencesModel.expandPath(
            supportDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let cachePath = PreferencesModel.expandPath(
            cacheDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let supportURL = supportPath.isEmpty ? nil : URL(fileURLWithPath: supportPath, isDirectory: true)
        let cacheURL = cachePath.isEmpty ? nil : URL(fileURLWithPath: cachePath, isDirectory: true)

        let configPath = supportURL?.appendingPathComponent("config.json").path ?? "(support directory not set)"
        let cacheFile = cacheURL?.appendingPathComponent("library.json").path ?? "(cache directory not set)"
        let artworkPath = supportURL?.appendingPathComponent("artwork", isDirectory: true).path ?? "(support directory not set)"
        configPathSummaryLabel.stringValue = """
        config.json: \(configPath)
        Library cache: \(cacheFile)
        Downloaded artwork: \(artworkPath)/<backend>/
        """
    }

    private func markDirty() {
        guard !isApplyingProgrammaticValues else { return }
        setDirty(true)
    }

    private func setDirty(_ dirty: Bool) {
        isDirty = dirty
        window?.isDocumentEdited = dirty
        saveStatusLabel.stringValue = dirty ? "Unsaved changes" : "No unsaved changes"
    }

    // MARK: - Saving

    @objc private func saveClicked(_ sender: Any?) {
        if saveDraft() {
            saveStatusLabel.stringValue = "Saved"
        }
    }

    @discardableResult
    private func saveDraft() -> Bool {
        _ = window?.makeFirstResponder(nil)

        let issues = executableIssues()
        if !issues.isEmpty && !confirmSavingIssues(issues) {
            return false
        }

        do {
            let config = try buildConfig()
            try config.save()
            savedConfig = config
            draftEmulators = config.emulators
            setDirty(false)
            saveStatusLabel.stringValue = "Saved"
            onApply(config)
            return true
        } catch {
            presentAlert(
                title: "Could not save preferences",
                message: error.localizedDescription,
                style: .critical
            )
            return false
        }
    }

    private func buildConfig() throws -> AppConfig {
        let supportPath = PreferencesModel.expandPath(
            supportDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let cachePath = PreferencesModel.expandPath(
            cacheDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard !supportPath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Support directory cannot be empty.")
        }
        guard !cachePath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Cache directory cannot be empty.")
        }

        let paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: supportPath, isDirectory: true),
            cacheDirectory: URL(fileURLWithPath: cachePath, isDirectory: true)
        )
        let recoil = try PreferencesModel.recoilConfig(
            enabled: recoilEnabledButton.state == .on,
            host: recoilHostField.stringValue,
            portText: recoilPortField.stringValue,
            existing: savedConfig.recoil
        )
        let sinden = try PreferencesModel.sindenBorderConfig(
            enabled: sindenEnabledButton.state == .on,
            thicknessText: sindenThicknessField.stringValue,
            existing: savedConfig.sindenBorder
        )
        let screenIndex = try PreferencesModel.cabinetScreenIndex(cabinetScreenField.stringValue)

        return AppConfig(
            emulators: draftEmulators.map { PreferencesModel.normalizedEmulator($0) },
            cabinetScreenIndex: screenIndex,
            downloadArtwork: downloadArtworkButton.state == .on,
            thumbnailSystems: savedConfig.thumbnailSystems,
            recoil: recoil,
            sindenBorder: sinden,
            paths: paths
        )
    }

    private func executableIssues() -> [String] {
        draftEmulators.compactMap { emulator in
            let path = PreferencesModel.expandPath(emulator.executable)
            if path.isEmpty {
                return "\(emulator.displayName): no executable selected"
            }
            guard FileManager.default.isExecutableFile(atPath: path) else {
                return "\(emulator.displayName): \(path) is missing or not executable"
            }
            return nil
        }
    }

    private func confirmSavingIssues(_ issues: [String]) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some game sources have no usable executable"
        alert.informativeText = issues.joined(separator: "\n") + "\n\nSave anyway? You can fix these paths later."
        alert.addButton(withTitle: "Save Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func revertClicked(_ sender: Any?) {
        loadFromSavedConfig()
        saveStatusLabel.stringValue = "Reverted to saved settings"
    }

    private func presentAlert(title: String, message: String, style: NSAlert.Style = .warning) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Emulator actions

    @objc private func addEmulator(_ sender: NSButton) {
        let backends = EmulatorProviderFactory.backends
        guard !backends.isEmpty else {
            presentAlert(title: "No emulator backends", message: "No backends are registered in EmulatorProviderFactory.")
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

        guard confirmExecutableBeforeAdd(executable) else { return }
        guard confirmDuplicateBackend(backendID) else { return }

        let emulator = EmulatorConfig(
            id: backendID,
            displayName: displayName.isEmpty ? PreferencesModel.backendDisplayName(backendID) : displayName,
            executable: executable
        )
        draftEmulators.append(emulator)
        reloadEmulatorTable(selecting: draftEmulators.count - 1)
        markDirty()
    }

    @objc private func addBackendChanged(_ sender: NSPopUpButton) {
        guard let backendID = sender.titleOfSelectedItem else { return }
        addNameField?.stringValue = PreferencesModel.backendDisplayName(backendID)
    }

    @objc private func browseAddExecutable(_ sender: NSButton) {
        guard let path = chooseExecutable(initialPath: addExecutableField?.stringValue ?? "") else { return }
        addExecutableField?.stringValue = path
    }

    private func confirmExecutableBeforeAdd(_ path: String) -> Bool {
        if !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
            return true
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if path.isEmpty {
            alert.messageText = "No executable selected"
            alert.informativeText = "Mamer can add this game source, but it will not scan or launch until you set an executable path."
        } else {
            alert.messageText = "Executable not found"
            alert.informativeText = "\(path) does not exist or is not executable. Add the source anyway?"
        }
        alert.addButton(withTitle: "Add Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmDuplicateBackend(_ backendID: String) -> Bool {
        guard draftEmulators.contains(where: { $0.id == backendID }) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Duplicate backend id"
        alert.informativeText = "Another game source already uses the “\(backendID)” backend. Mamer allows this, but both entries share the same backend id and the library will merge them."
        alert.addButton(withTitle: "Add Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func removeEmulator(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex else { return }
        let removed = draftEmulators.remove(at: index)
        let next = draftEmulators.isEmpty ? nil : min(index, draftEmulators.count - 1)
        reloadEmulatorTable(selecting: next)
        markDirty()
        NSLog("Preferences: removed %@; media and artwork directories were not deleted", removed.id)
    }

    // MARK: - Directory actions

    @objc private func browseExecutable(_ sender: NSButton) {
        guard selectedEmulatorIndex != nil else { return }
        guard let path = chooseExecutable(initialPath: executableField.stringValue) else { return }
        executableField.stringValue = path
        updateSelectedEmulator { $0.executable = path }
        markDirty()
    }

    /// Runs an open panel for picking an emulator executable. Returns the
    /// chosen path, or nil when the user cancels.
    private func chooseExecutable(initialPath: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the emulator executable"
        let current = PreferencesModel.expandPath(initialPath)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    @objc private func browseSupportDirectory(_ sender: NSButton) {
        browseDirectory(into: supportDirectoryField, message: "Choose the support directory")
    }

    @objc private func browseCacheDirectory(_ sender: NSButton) {
        browseDirectory(into: cacheDirectoryField, message: "Choose the cache directory")
    }

    private func browseDirectory(into field: NSTextField, message: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = message
        let current = PreferencesModel.expandPath(field.stringValue)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        field.stringValue = url.path
        updateDirectorySummary()
        markDirty()
    }

    @objc private func addMediaDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex else { return }
        let start = draftEmulators[index].mediaDirectories.last?.path
        let urls = chooseDirectories(message: "Choose media directories", startingAt: start)
        guard !urls.isEmpty else { return }
        for url in urls {
            draftEmulators[index].mediaDirectories.append(MediaDirectoryConfig(path: url.path, group: nil))
        }
        mediaTable.reloadData()
        mediaTable.selectRowIndexes(
            IndexSet(integer: draftEmulators[index].mediaDirectories.count - 1),
            byExtendingSelection: false
        )
        markDirty()
        updateButtonStates()
    }

    @objc private func removeMediaDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex,
              mediaTable.selectedRow >= 0,
              draftEmulators[index].mediaDirectories.indices.contains(mediaTable.selectedRow) else { return }
        draftEmulators[index].mediaDirectories.remove(at: mediaTable.selectedRow)
        mediaTable.reloadData()
        markDirty()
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
        let start = draftEmulators[index].artworkDirectories.last
        let urls = chooseDirectories(message: "Choose artwork directories", startingAt: start)
        guard !urls.isEmpty else { return }
        draftEmulators[index].artworkDirectories.append(contentsOf: urls.map(\.path))
        artworkTable.reloadData()
        artworkTable.selectRowIndexes(
            IndexSet(integer: draftEmulators[index].artworkDirectories.count - 1),
            byExtendingSelection: false
        )
        markDirty()
        updateButtonStates()
    }

    @objc private func removeArtworkDirectory(_ sender: NSButton) {
        guard let index = selectedEmulatorIndex,
              artworkTable.selectedRow >= 0,
              draftEmulators[index].artworkDirectories.indices.contains(artworkTable.selectedRow) else { return }
        draftEmulators[index].artworkDirectories.remove(at: artworkTable.selectedRow)
        artworkTable.reloadData()
        markDirty()
        updateButtonStates()
    }

    private func chooseDirectories(message: String, startingAt path: String?) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = "Add"
        panel.message = message
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: PreferencesModel.expandPath(path))
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    // MARK: - Live editing

    private func updateSelectedEmulator(_ mutate: (inout EmulatorConfig) -> Void) {
        guard let index = selectedEmulatorIndex else { return }
        mutate(&draftEmulators[index])
        let rows = IndexSet(integer: index)
        let columns = IndexSet(integersIn: 0..<emulatorTable.numberOfColumns)
        emulatorTable.reloadData(forRowIndexes: rows, columnIndexes: columns)
    }

    @objc private func featureToggled(_ sender: NSButton) {
        updateFeatureEnabledStates()
        markDirty()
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
        } else if field === supportDirectoryField || field === cacheDirectoryField {
            updateDirectorySummary()
        }
        markDirty()
    }
}

// MARK: - NSWindowDelegate

extension PreferencesWindowController: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Your preference changes have not been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDraft()
        case .alertSecondButtonReturn:
            setDirty(false)
            return true
        default:
            return false
        }
    }
}

// MARK: - Text fields

extension PreferencesWindowController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        handleFieldChange(field)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        if field === executableField || field === supportDirectoryField || field === cacheDirectoryField {
            let expanded = PreferencesModel.expandPath(field.stringValue)
            if !expanded.isEmpty, expanded != field.stringValue {
                field.stringValue = expanded
                if field === executableField {
                    updateSelectedEmulator { $0.executable = expanded }
                }
            }
        }
        if field === supportDirectoryField || field === cacheDirectoryField {
            updateDirectorySummary()
        }
        markDirty()
    }
}

// MARK: - Tables

extension PreferencesWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === emulatorTable {
            return draftEmulators.count
        }
        guard let index = selectedEmulatorIndex else { return 0 }
        if tableView === mediaTable {
            return draftEmulators[index].mediaDirectories.count
        }
        if tableView === artworkTable {
            return draftEmulators[index].artworkDirectories.count
        }
        return 0
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let column = tableColumn?.identifier.rawValue ?? ""
        if tableView === emulatorTable {
            guard draftEmulators.indices.contains(row) else { return nil }
            let emulator = draftEmulators[row]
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
            guard draftEmulators[index].mediaDirectories.indices.contains(row) else { return nil }
            let directory = draftEmulators[index].mediaDirectories[row]
            return column == "group" ? (directory.group ?? "") : directory.path
        }
        if tableView === artworkTable {
            guard draftEmulators[index].artworkDirectories.indices.contains(row) else { return nil }
            return draftEmulators[index].artworkDirectories[row]
        }
        return nil
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard tableView === mediaTable,
              tableColumn?.identifier.rawValue == "group",
              let index = selectedEmulatorIndex,
              draftEmulators[index].mediaDirectories.indices.contains(row) else { return }
        let text = (object as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        draftEmulators[index].mediaDirectories[row].group = (text?.isEmpty ?? true) ? nil : text
        markDirty()
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        tableView === mediaTable && tableColumn?.identifier.rawValue == "group"
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView else { return }
        if table === emulatorTable {
            reloadDetail()
        }
        updateButtonStates()
    }
}
