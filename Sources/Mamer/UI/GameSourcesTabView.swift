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
/// directories and launch arguments. Composes one section object per
/// table and owns the detail fields; the draft emulator list lives in
/// `SourcesEmulatorDraft` and the window controller reads it back when
/// building the saved config.
@MainActor
final class GameSourcesTabView: NSView, NSTextFieldDelegate {
    weak var delegate: GameSourcesTabViewDelegate?

    var emulators: [EmulatorConfig] { draft.emulators }
    var selectedEmulatorIndex: Int? { draft.selectedIndex }
    private var isApplyingProgrammaticValues = false

    private let draft: SourcesEmulatorDraft
    private let emulatorList: SourcesEmulatorListSection
    private let mediaDirectories: SourcesMediaDirectoriesSection
    private let artworkDirectories: SourcesArtworkDirectoriesSection

    private let displayNameField = NSTextField()
    private let executableField = NSTextField()
    private let extraArgsField = NSTextField()
    private let lightgunArgsField = NSTextField()
    private let addEmulatorButton = NSButton()
    private let removeEmulatorButton = NSButton()
    private let browseExecutableButton = NSButton()
    private var detailControls: [NSControl] = []
    /// The detail text fields by the emulator value each one edits.
    private var detailFields: [(field: NSTextField, kind: SourcesDetailField)] {
        [
            (displayNameField, .displayName),
            (executableField, .executable),
            (extraArgsField, .extraArgs),
            (lightgunArgsField, .lightgunArgs),
        ]
    }

    // MARK: - Loading

    /// Replaces the draft emulator list (window show/revert).
    func setEmulators(_ emulators: [EmulatorConfig]) {
        isApplyingProgrammaticValues = true
        draft.replaceEmulators(emulators)
        reloadEmulatorTable(selecting: emulators.isEmpty ? nil : 0)
        isApplyingProgrammaticValues = false
    }

    // MARK: - Layout

    override init(frame frameRect: NSRect) {
        let draft = SourcesEmulatorDraft()
        self.draft = draft
        emulatorList = SourcesEmulatorListSection(draft: draft)
        mediaDirectories = SourcesMediaDirectoriesSection(draft: draft)
        artworkDirectories = SourcesArtworkDirectoriesSection(draft: draft)
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]

        wireSections()
        let emulatorTable = emulatorList.table
        let mediaTable = mediaDirectories.table
        let artworkTable = artworkDirectories.table
        let addMediaDirectoryButton = mediaDirectories.addButton
        let removeMediaDirectoryButton = mediaDirectories.removeButton
        let addArtworkDirectoryButton = artworkDirectories.addButton
        let removeArtworkDirectoryButton = artworkDirectories.removeButton
        PrefsLayout.configureField(displayNameField, delegate: self)
        PrefsLayout.configureField(executableField, placeholder: "/path/to/emulator", delegate: self)
        PrefsLayout.configureField(extraArgsField, placeholder: "-artwork_crop -fallback_artwork mamer-fallback", delegate: self)
        PrefsLayout.configureField(lightgunArgsField, placeholder: "-lightgun", delegate: self)
        PrefsLayout.configureButton(addEmulatorButton, title: "Add…", target: self, action: #selector(addEmulator(_:)))
        PrefsLayout.configureButton(removeEmulatorButton, title: "Remove", target: self, action: #selector(removeEmulator(_:)))
        PrefsLayout.configureButton(browseExecutableButton, title: "Browse…", target: self, action: #selector(browseExecutable(_:)))
        for (field, kind) in detailFields {
            field.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        }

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
        let mediaHint = NSTextField(wrappingLabelWithString: "Double-click a path or group (the system hint) to edit it. Removing a directory only removes it from the config; files on disk are untouched.")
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

        detailControls = [displayNameField, executableField, browseExecutableButton]
            + mediaDirectories.controls
            + artworkDirectories.controls
            + [extraArgsField, lightgunArgsField]
        reloadDetail()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Routes the sections' requests: selection drives the detail pane,
    /// edits mark the window dirty, and open panels stay with the delegate.
    private func wireSections() {
        emulatorList.onSelectionChanged = { [weak self] in
            self?.reloadDetail()
        }
        let chooseDirectories: (String, String?) -> [URL] = { [weak self] message, path in
            self?.delegate?.sourcesTabChooseDirectories(message: message, startingAt: path) ?? []
        }
        let markDirty: () -> Void = { [weak self] in
            self?.delegate?.sourcesTabMarkDirty()
        }
        mediaDirectories.chooseDirectories = chooseDirectories
        mediaDirectories.onEdit = markDirty
        artworkDirectories.chooseDirectories = chooseDirectories
        artworkDirectories.onEdit = markDirty
    }

    // MARK: - Table reload

    private func reloadEmulatorTable(selecting index: Int?) {
        emulatorList.reload(selecting: index)
        reloadDetail()
    }

    private func reloadDetail() {
        let emulator = draft.selectedEmulator
        for control in detailControls {
            control.isEnabled = emulator != nil
        }
        isApplyingProgrammaticValues = true
        for (field, kind) in detailFields {
            field.stringValue = emulator.map(kind.text(for:)) ?? ""
        }
        isApplyingProgrammaticValues = false
        mediaDirectories.reload()
        artworkDirectories.reload()
        updateButtonStates()
    }

    private func updateButtonStates() {
        removeEmulatorButton.isEnabled = draft.selectedIndex != nil
        mediaDirectories.updateButtonStates()
        artworkDirectories.updateButtonStates()
    }

    // MARK: - Emulator actions

    @objc private func addEmulator(_ sender: NSButton) {
        let backends = EmulatorProviderFactory.backendIDs
        guard !backends.isEmpty else {
            delegate?.sourcesTabPresentAlert(title: "No emulator backends", message: "No backends are registered in EmulatorProviderFactory.", style: .warning)
            return
        }
        let sheet = SourcesAddSheetController(backends: backends) { [weak self] initialPath in
            self?.delegate?.sourcesTabChooseExecutable(initialPath: initialPath)
        }
        guard let emulator = sheet.runModal() else { return }

        guard delegate?.sourcesTabConfirmExecutableBeforeAdd(emulator.executable) == true else { return }
        guard delegate?.sourcesTabConfirmDuplicateBackend(emulator.id) == true else { return }

        reloadEmulatorTable(selecting: draft.append(emulator))
        delegate?.sourcesTabMarkDirty()
    }

    @objc private func removeEmulator(_ sender: NSButton) {
        guard let (removed, next) = draft.removeSelected() else { return }
        reloadEmulatorTable(selecting: next)
        delegate?.sourcesTabMarkDirty()
        NSLog("Preferences: removed %@; media and artwork directories were not deleted", removed.id)
    }

    @objc private func browseExecutable(_ sender: NSButton) {
        guard draft.selectedIndex != nil else { return }
        guard let path = delegate?.sourcesTabChooseExecutable(initialPath: executableField.stringValue) else { return }
        executableField.stringValue = path
        updateSelectedEmulator { $0.executable = path }
        delegate?.sourcesTabMarkDirty()
    }

    // MARK: - Live editing

    private func updateSelectedEmulator(_ mutate: (inout EmulatorConfig) -> Void) {
        guard draft.updateSelected(mutate) else { return }
        emulatorList.reloadSelectedRow()
    }

    /// The emulator value a detail field edits, from its identifier.
    private func detailKind(of field: NSTextField) -> SourcesDetailField? {
        field.identifier.flatMap { SourcesDetailField(rawValue: $0.rawValue) }
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        if let kind = detailKind(of: field) {
            let text = field.stringValue
            updateSelectedEmulator { kind.apply(text, to: &$0) }
        }
        delegate?.sourcesTabMarkDirty()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isApplyingProgrammaticValues,
              let field = notification.object as? NSTextField else { return }
        if let kind = detailKind(of: field),
           let committed = kind.committedText(for: field.stringValue) {
            field.stringValue = committed
            updateSelectedEmulator { kind.apply(committed, to: &$0) }
        }
        delegate?.sourcesTabMarkDirty()
    }
}
