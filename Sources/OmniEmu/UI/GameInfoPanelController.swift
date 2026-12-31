import AppKit
import SwiftUI

/// Modeless "Get Info" panel for one game, Finder-style: edits write
/// straight into the overrides store and the library re-layers immediately.
/// Reused across games; `present(game:)` repopulates the fields.
@MainActor
final class GameInfoPanelController: NSWindowController, NSTextFieldDelegate {
    private let overrides: GameInfoOverridesStore
    private let metadataEditor: GameMetadataEditing & GameMediaEditing
    /// Per-game MAME device assignments (shared with the MAME provider, so
    /// edits here reach the next launch).
    private let gameMappings: MAMEGameMappingStore
    private let padLayouts: PadLayoutPresenter?
    private let padLayoutLabel = NSTextField(labelWithString: "")
    /// System-wide assignments shown as placeholders; empty fields inherit
    /// these. Read on every `present(game:)` so a Preferences save is
    /// reflected the next time the panel is shown.
    private let systemMappings: () -> MAMEMappingConfig
    /// Global MAME port overrides: what a game's unlisted ports use,
    /// shown in the controls sheet.
    private let globalPorts: () -> MAMEPortOverrides
    private let fileRevealer: FileRevealing
    /// Reads pictures dragged from the Finder.
    private let files: FileSystem
    /// The rows, which scroll when the window is shorter than they are.
    private let form = NSView()
    /// The part of the screen a window may cover: no menu bar, no Dock.
    private let visibleScreen: @MainActor (NSWindow) -> NSRect?
    private var game: GameDefinition?
    /// True while fields are populated from the game; suppresses saves.
    private var isLoading = false

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    /// Which disc or copy launches, for games the library grouped from
    /// several files; its grid row is hidden for single-file games.
    private let mediaPopup = NSPopUpButton()
    /// The file the game loads, by name, beside its Show in Finder button.
    private let fileLabel = NSTextField(labelWithString: "")
    private let showInFinderButton = NSButton(title: String(localized: "Show in Finder"), target: nil, action: nil)
    private var mediaRow: NSGridRow?
    /// Shown for games on network drives only.
    let copyCheckbox = NSButton(checkboxWithTitle: String(localized: "Copy to this Mac to play"), target: nil, action: nil)
    private(set) var copyRow: NSGridRow?
    /// Whether anything here says what cabinet mode does with a game.
    var offersCabinetMode = false {
        didSet {
            guard offersCabinetMode != oldValue else { return }
            showChangesHint()
            populateLinked()
        }
    }
    private(set) lazy var changesHint = hintLabel("")
    /// Shown for games with a `LinkedCabinet` only, and with cabinet mode.
    let linkedCheckbox = NSButton(checkboxWithTitle: String(localized: "Two players side by side in cabinet mode"), target: nil, action: nil)
    private(set) var linkedRow: NSGridRow?
    /// The words on the marquee; shown for games played in a cabinet only.
    let marqueeField = NSTextField()
    private(set) var marqueeRow: NSGridRow?
    /// What the game's platform does unless the box says otherwise.
    private let copiesRemoteGames: (_ consoleKey: String) -> Bool
    /// Whether they are copied whatever the user chooses.
    private let needsLocalGames: (_ consoleKey: String) -> Bool
    private let isRemote: @Sendable (URL) -> Bool
    private let links: LinkOpening
    /// The custom title; its placeholder is the game's own title.
    private let customTitleField = NSTextField()
    /// The sort title; its placeholder is what the game sorts as without one.
    private let sortTitleField = NSTextField()
    private let yearField = NSTextField()
    private let genrePopup = NSPopUpButton()
    private let genreHint = NSTextField(labelWithString: "")
    private let autoControllersCheckbox = NSButton(checkboxWithTitle: String(localized: "Use detected controllers"), target: nil, action: nil)
    private let detectedLabel = NSTextField(labelWithString: "")
    private var kindCheckboxes: [ControllerKind: NSButton] = [:]
    private let artworkPopup = NSPopUpButton()
    private let matchField = NSTextField()
    /// "Matched: <entry> · <source> ↗", opening the entry's page; hidden
    /// when the match was typed rather than chosen.
    private let matchedLinkButton = NSButton(title: "", target: nil, action: nil)
    private let descriptionLabel = NSTextField(wrappingLabelWithString: "")
    /// How the game will likely run; shown for the built-in player's only.
    let outlookLabel = NSTextField(labelWithString: "")
    let outlookHint = NSTextField(wrappingLabelWithString: "")
    private(set) var outlookRows: [NSGridRow] = []
    private let outlook: GameOutlookReading?
    private let mappingStack = NSStackView()
    /// Shows the validation error of the last rejected device pair; hidden
    /// (and so out of the stack's layout) while there is none.
    private let mappingErrorLabel = NSTextField(labelWithString: "")
    /// Per-game MAME port overrides: a summary and the button opening the
    /// controls sheet; emptied for games outside the MAME arcade set.
    private let controlsStack = NSStackView()
    private let controlsSummaryLabel = NSTextField(wrappingLabelWithString: "")
    /// End-of-editing handlers per text field, keyed by the field's
    /// identifier, so the delegate callback never inspects field identity.
    private var textEditHandlers: [NSUserInterfaceItemIdentifier: () -> Void] = [:]

    private struct MappingRow {
        let kind: ControllerKind
        let player1Field: NSTextField
        let player2Field: NSTextField
    }

    private enum FieldID {
        static let customTitle = NSUserInterfaceItemIdentifier("gameInfo.customTitle")
        static let sortTitle = NSUserInterfaceItemIdentifier("gameInfo.sortTitle")
        static let year = NSUserInterfaceItemIdentifier("gameInfo.year")
        static let marquee = NSUserInterfaceItemIdentifier("gameInfo.marquee")
        static let match = NSUserInterfaceItemIdentifier("gameInfo.match")
        static let mappingPrefix = "gameInfo.mapping."

        static func mapping(_ kind: ControllerKind, player: Int) -> NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier("\(mappingPrefix)\(kind.rawValue).p\(player)")
        }
    }

    init(
        overrides: GameInfoOverridesStore,
        metadataEditor: GameMetadataEditing & GameMediaEditing,
        gameMappings: MAMEGameMappingStore,
        fileRevealer: FileRevealing,
        systemMappingsProvider: @escaping () -> MAMEMappingConfig,
        globalPortsProvider: @escaping () -> MAMEPortOverrides = { MAMEPortOverrides() },
        padLayouts: PadLayoutPresenter? = nil,
        copiesRemoteGames: @escaping (_ consoleKey: String) -> Bool = { _ in false },
        needsLocalGames: @escaping (_ consoleKey: String) -> Bool = { _ in false },
        isRemote: @escaping @Sendable (URL) -> Bool,
        links: LinkOpening,
        files: FileSystem,
        outlook: GameOutlookReading? = nil,
        visibleScreen: @escaping @MainActor (NSWindow) -> NSRect? = { ($0.screen ?? NSScreen.main)?.visibleFrame }
    ) {
        self.visibleScreen = visibleScreen
        self.outlook = outlook
        self.files = files
        self.links = links
        self.copiesRemoteGames = copiesRemoteGames
        self.needsLocalGames = needsLocalGames
        self.isRemote = isRemote
        self.padLayouts = padLayouts
        self.fileRevealer = fileRevealer
        self.overrides = overrides
        self.metadataEditor = metadataEditor
        self.gameMappings = gameMappings
        self.systemMappings = systemMappingsProvider
        self.globalPorts = globalPortsProvider
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Game Info")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 440, height: 360)
        super.init(window: window)
        buildContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Fills the panel with one game's effective values and override state,
    /// then brings the window forward.
    func present(game: GameDefinition) {
        self.game = game
        isLoading = true
        defer { isLoading = false }

        let override = overrides.overrides(for: game.id)
        populateHeader(game)
        populateTitles(game, override: override)
        populateOutlook(game)
        populateMedia(game, override: override)
        populateMarquee(game, override: override)
        populateYearGenre(game, override: override)
        populateControllers(game, override: override)
        populateArtwork(game, override: override)
        rebuildMappingRows(for: game)
        rebuildControlsSection(for: game)

        fitToScreen()
        showWindow(nil)
    }

    /// Makes the window tall enough for every row, as far as the screen
    /// allows; the rows scroll in what is left.
    private func fitToScreen() {
        guard let window, let visible = visibleScreen(window) else { return }
        form.layoutSubtreeIfNeeded()
        var wanted = window.frame
        let needed = window.frameRect(forContentRect: NSRect(origin: .zero, size: form.fittingSize)).height
        if needed > wanted.height {
            // Grows downwards, under a title bar that stays.
            wanted.origin.y -= needed - wanted.height
            wanted.size.height = needed
        }
        let fitted = PreferencesModel.frame(wanted, fittingIn: visible, minimum: window.minSize)
        if fitted != window.frame { window.setFrame(fitted, display: true) }
    }

    private func populateHeader(_ game: GameDefinition) {
        titleLabel.stringValue = game.displayTitle
        subtitleLabel.stringValue = GameInfoText.subtitle(for: game)
    }

    private func populateTitles(_ game: GameDefinition, override: GameInfoOverrides) {
        customTitleField.stringValue = override.customTitle ?? ""
        customTitleField.placeholderString = game.title
        sortTitleField.stringValue = override.sortTitle ?? ""
        sortTitleField.placeholderString = game.displayTitle
    }

    private func populateOutlook(_ game: GameDefinition) {
        outlookRows.forEach { $0.isHidden = true }
        guard let outlook else { return }
        Task { [weak self] in
            // Another game may have been chosen meanwhile.
            guard let found = await outlook.outlook(for: game), let self, self.game == game else { return }
            self.outlookLabel.stringValue = found.summary
            self.outlookHint.stringValue = found.explanation
            self.outlookRows.forEach { $0.isHidden = false }
            self.fitToScreen()
        }
    }

    private func populateMarquee(_ game: GameDefinition, override: GameInfoOverrides) {
        marqueeField.stringValue = override.marqueeText ?? ""
        marqueeRow?.isHidden = !ArcadeCabinet.surrounds(game)
    }

    private func populateMedia(_ game: GameDefinition, override: GameInfoOverrides) {
        let menu = GameInfoMediaMenu(
            choices: game.mediaChoices,
            defaultURL: game.defaultMediaURL,
            selectedPath: override.mediaPath
        )
        mediaPopup.removeAllItems()
        for option in menu.options {
            let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
            item.representedObject = option.path
            mediaPopup.menu?.addItem(item)
        }
        mediaPopup.selectItem(at: menu.selectedIndex)
        mediaRow?.isHidden = !menu.isChoosable
        populateFile()
    }

    /// The disc or copy the Load menu has chosen; the default copy when
    /// the menu has no choice stored.
    private var loadedFileURL: URL? {
        guard let game else { return nil }
        return (mediaPopup.selectedItem?.representedObject as? String).map { URL(fileURLWithPath: $0) }
            ?? game.defaultMediaURL
    }

    private func populateFile() {
        let url = loadedFileURL
        fileLabel.stringValue = url?.lastPathComponent ?? ""
        fileLabel.toolTip = url?.path
        showInFinderButton.isEnabled = url != nil && game?.available == true
        populateCopying(url)
        populateLinked()
    }

    private func showChangesHint() {
        changesHint.stringValue = offersCabinetMode
            ? String(localized: "Changes apply immediately and are shared with cabinet mode.")
            : String(localized: "Changes apply right away.")
    }

    private func populateLinked() {
        guard let game else { return }
        linkedRow?.isHidden = !offersCabinetMode || LinkedCabinet.cabinet(for: game) == nil
        linkedCheckbox.state = overrides.playsLinked(game) ? .on : .off
    }

    private func populateCopying(_ url: URL?) {
        guard let game else { return }
        let own = overrides.overrides(for: game.id).copiesToLocal
        let isLocked = needsLocalGames(game.consoleKey)
        copyCheckbox.state = isLocked || own ?? copiesRemoteGames(game.consoleKey) ? .on : .off
        copyCheckbox.isEnabled = !isLocked
        copyCheckbox.toolTip = isLocked ? GameInfoText.needsLocalGames : String(localized: "Preferences > Directories sets how long the copy is kept.")
        copyRow?.isHidden = true
        guard let url else { return }
        BackgroundDiskWork.run { [isRemote] in isRemote(url) } then: { [weak self] isRemote in
            // Another game or disc may have been chosen meanwhile.
            guard let self, self.loadedFileURL == url else { return }
            self.copyRow?.isHidden = !isRemote
            if isRemote { self.fitToScreen() }
        }
    }

    private func populateYearGenre(_ game: GameDefinition, override: GameInfoOverrides) {
        yearField.stringValue = override.year ?? ""
        yearField.placeholderString = game.year ?? String(localized: "Unknown")

        let menu = GameInfoGenreMenu(overrideGenre: override.genre)
        genrePopup.removeAllItems()
        for option in menu.options {
            let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
            item.representedObject = option.genre
            genrePopup.menu?.addItem(item)
        }
        genrePopup.selectItem(at: menu.selectedIndex)
        genreHint.stringValue = GameInfoText.genreHint(for: game)
    }

    private func populateArtwork(_ game: GameDefinition, override: GameInfoOverrides) {
        let menu = GameInfoArtworkMenu(
            pinnedAgentID: override.artworkAgentID,
            sources: metadataEditor.artworkSources(for: game)
        )
        artworkPopup.removeAllItems()
        for option in menu.options {
            let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
            item.representedObject = option.agentID
            artworkPopup.menu?.addItem(item)
        }
        artworkPopup.selectItem(at: menu.selectedIndex)
        matchField.stringValue = override.matchName ?? ""
        matchField.placeholderString = game.serial ?? game.title
        showMatchedEntry(override.matchName == nil ? nil : override.matchedEntry)
        descriptionLabel.stringValue = GameInfoText.description(metadataEditor.fetchedInfo(for: game), players: game.players)
        descriptionLabel.isHidden = descriptionLabel.stringValue.isEmpty
    }

    private func populateControllers(_ game: GameDefinition, override: GameInfoOverrides) {
        let manual = override.controllerKinds != nil
        autoControllersCheckbox.state = manual ? .off : .on
        for (kind, checkbox) in kindCheckboxes {
            checkbox.state = override.controllerKinds?.contains(kind) == true ? .on : .off
            checkbox.isEnabled = manual
        }
        detectedLabel.stringValue = GameInfoText.detectedControllers(game.controllerKinds)
    }

    /// Rebuilds the MAME device rows for the presented game; which kinds
    /// get a row is decided by `GameInfoDeviceMapping.kinds(for:)`.
    private func rebuildMappingRows(for game: GameDefinition) {
        textEditHandlers = textEditHandlers.filter { !$0.key.rawValue.hasPrefix(FieldID.mappingPrefix) }
        showMappingError(nil)
        for view in mappingStack.arrangedSubviews {
            mappingStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let kinds = GameInfoDeviceMapping.kinds(for: game)
        guard !kinds.isEmpty else { return }

        mappingStack.addArrangedSubview(separator())
        mappingStack.addArrangedSubview(sectionLabel(String(localized: "MAME devices (empty inherits Preferences)")))
        let system = systemMappings()
        let override = gameMappings.mapping(for: game.shortName)
        for kind in kinds {
            let row = makeMappingRow(
                kind: kind,
                system: system.assignment(for: kind),
                stored: override?.assignment(for: kind)
            )
            mappingStack.addArrangedSubview(deviceRow(kind: kind, row: row))
        }
        mappingStack.addArrangedSubview(hintLabel(String(localized: "Player 1 / player 2 device number in MAME's order (lightgun devices and joysticks both start at 1).")))
        mappingStack.addArrangedSubview(mappingErrorLabel)
    }

    /// The game's pad layout, where its emulator takes one.
    private func addPadLayoutSection(for game: GameDefinition) {
        guard let padLayouts, padLayouts.canEdit(game) else { return }
        let button = NSButton(title: String(localized: "Edit Button Layout…"), target: self, action: #selector(editPadLayout))
        button.bezelStyle = .rounded
        padLayoutLabel.stringValue = padLayouts.summary(for: game)
        controlsStack.addArrangedSubview(separator())
        controlsStack.addArrangedSubview(sectionLabel(String(localized: "Gamepads")))
        controlsStack.addArrangedSubview(padLayoutLabel)
        controlsStack.addArrangedSubview(button)
    }

    @objc private func editPadLayout() {
        guard let game, let window, let padLayouts else { return }
        padLayouts.editGame(game, on: window) { [weak self] in
            guard let self, self.game?.id == game.id else { return }
            self.padLayoutLabel.stringValue = padLayouts.summary(for: game)
        }
    }

    /// Rebuilds the controls sections for the presented game: its pad
    /// layout, and the MAME ports, shown
    /// only where `GameInfoPortOverrides.isAvailable(for:)` says per-game
    /// port overrides apply.
    private func rebuildControlsSection(for game: GameDefinition) {
        for view in controlsStack.arrangedSubviews {
            controlsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        addPadLayoutSection(for: game)
        guard GameInfoPortOverrides.isAvailable(for: game) else { return }

        let editButton = NSButton(title: String(localized: "Edit Controls…"), target: self, action: #selector(editControls))
        editButton.setAccessibilityHelp(String(localized: "Override MAME inputs for this game only."))
        controlsStack.addArrangedSubview(separator())
        controlsStack.addArrangedSubview(sectionLabel(String(localized: "MAME controls (unlisted ports use Preferences)")))
        controlsStack.addArrangedSubview(controlsSummaryLabel)
        controlsStack.addArrangedSubview(editButton)
        showControlsSummary(for: game)
    }

    private func showControlsSummary(for game: GameDefinition) {
        controlsSummaryLabel.stringValue = GameInfoPortOverrides.summary(
            gameMappings.mapping(for: game.shortName)?.ports ?? MAMEPortOverrides()
        )
    }

    /// Opens the per-game controls sheet; Save writes the ports into the
    /// per-game mapping store, keeping the game's device overrides.
    @objc private func editControls() {
        guard let game else { return }
        let sheet = MAMEGameControlsSheetController(
            gameTitle: game.displayTitle,
            shortName: game.shortName,
            overrides: gameMappings.mapping(for: game.shortName)?.ports ?? MAMEPortOverrides(),
            globalPorts: globalPorts(),
            onSave: { [weak self] ports in self?.savePorts(ports, for: game) }
        )
        window?.beginSheet(NSWindow(contentViewController: sheet))
    }

    private func savePorts(_ ports: MAMEPortOverrides, for game: GameDefinition) {
        var mapping = gameMappings.mapping(for: game.shortName) ?? MAMEGameMapping()
        mapping.ports = ports
        gameMappings.set(mapping, for: game.shortName)
        if self.game?.id == game.id {
            showControlsSummary(for: game)
        }
    }

    /// One kind's pair of device fields: the system-wide assignment as
    /// placeholders, the per-game override as values, and both fields
    /// registered to save the row when editing ends.
    private func makeMappingRow(
        kind: ControllerKind,
        system: MAMEDeviceAssignment?,
        stored: MAMEDeviceAssignment?
    ) -> MappingRow {
        let p1 = deviceField()
        let p2 = deviceField()
        p1.placeholderString = system.map { String($0.player1Index) }
        p2.placeholderString = system.map { String($0.player2Index) }
        p1.stringValue = stored.map { String($0.player1Index) } ?? ""
        p2.stringValue = stored.map { String($0.player2Index) } ?? ""
        let row = MappingRow(kind: kind, player1Field: p1, player2Field: p2)
        for (player, field) in [(1, p1), (2, p2)] {
            let identifier = FieldID.mapping(kind, player: player)
            field.identifier = identifier
            textEditHandlers[identifier] = { [weak self] in self?.saveMapping(row) }
        }
        return row
    }

    /// Shows (or, with nil, hides) the device pair validation error.
    private func showMappingError(_ message: String?) {
        mappingErrorLabel.stringValue = message ?? ""
        mappingErrorLabel.isHidden = message == nil
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        return label
    }

    private func deviceField() -> NSTextField {
        let field = NSTextField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        field.delegate = self
        return field
    }

    private func deviceRow(kind: ControllerKind, row: MappingRow) -> NSView {
        return PrefsLayout.labeledRow(String(localized: "\(kind.label) devices"), controls: [row.player1Field, row.player2Field])
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor

        configureTitleField(
            customTitleField,
            id: FieldID.customTitle,
            accessibilityLabel: String(localized: "Title"),
            help: String(localized: "The title the library shows. Leave empty to use the game's own title.")
        ) { [weak self] in self?.saveCustomTitle() }
        configureTitleField(
            sortTitleField,
            id: FieldID.sortTitle,
            accessibilityLabel: String(localized: "Sort title"),
            help: String(localized: "What the library sorts the game by. Leave empty to sort by its title.")
        ) { [weak self] in self?.saveSortTitle() }

        configureTitleField(
            marqueeField,
            id: FieldID.marquee,
            accessibilityLabel: String(localized: "Cabinet sign"),
            help: String(localized: "The words above the screen of the game's cabinet. Leave empty for OMNIEMU.")
        ) { [weak self] in self?.saveMarquee() }
        marqueeField.placeholderString = "OMNIEMU"

        yearField.translatesAutoresizingMaskIntoConstraints = false
        yearField.widthAnchor.constraint(equalToConstant: 100).isActive = true
        yearField.delegate = self
        yearField.identifier = FieldID.year
        textEditHandlers[FieldID.year] = { [weak self] in self?.saveYear() }

        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        showInFinderButton.target = self
        showInFinderButton.action = #selector(showInFinder)
        showInFinderButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let fileRow = NSStackView(views: [fileLabel, showInFinderButton])
        fileRow.spacing = 8

        copyCheckbox.target = self
        copyCheckbox.action = #selector(copyToggled)

        linkedCheckbox.target = self
        linkedCheckbox.action = #selector(linkedToggled)
        linkedCheckbox.toolTip = String(localized: "Runs two linked cabinets, one for each player. In the library, the 2 Players button does.")

        mediaPopup.target = self
        mediaPopup.action = #selector(mediaChanged)
        mediaPopup.translatesAutoresizingMaskIntoConstraints = false
        mediaPopup.widthAnchor.constraint(equalToConstant: 320).isActive = true
        (mediaPopup.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle

        genrePopup.target = self
        genrePopup.action = #selector(genreChanged)
        genrePopup.translatesAutoresizingMaskIntoConstraints = false
        genrePopup.widthAnchor.constraint(equalToConstant: 180).isActive = true

        genreHint.font = .systemFont(ofSize: 11)
        genreHint.textColor = .secondaryLabelColor

        autoControllersCheckbox.target = self
        autoControllersCheckbox.action = #selector(autoControllersToggled)

        detectedLabel.font = .systemFont(ofSize: 11)
        detectedLabel.textColor = .secondaryLabelColor

        artworkPopup.target = self
        artworkPopup.action = #selector(artworkSourceChanged)
        artworkPopup.translatesAutoresizingMaskIntoConstraints = false
        artworkPopup.widthAnchor.constraint(equalToConstant: 260).isActive = true

        matchField.translatesAutoresizingMaskIntoConstraints = false
        matchField.widthAnchor.constraint(equalToConstant: 170).isActive = true
        matchField.delegate = self
        matchField.identifier = FieldID.match
        textEditHandlers[FieldID.match] = { [weak self] in self?.saveMatchName() }

        matchedLinkButton.isBordered = false
        matchedLinkButton.target = self
        matchedLinkButton.action = #selector(openMatchedEntry)
        matchedLinkButton.lineBreakMode = .byTruncatingMiddle
        matchedLinkButton.translatesAutoresizingMaskIntoConstraints = false
        matchedLinkButton.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true

        let findMatchButton = NSButton(title: String(localized: "Find Match…"), target: self, action: #selector(findMatch))
        let matchRow = NSStackView(views: [matchField, findMatchButton])
        matchRow.orientation = .horizontal
        matchRow.spacing = 8

        let mediaButton = NSButton(title: String(localized: "Edit Media…"), target: self, action: #selector(editMedia))
        let refreshButton = NSButton(title: String(localized: "Refresh"), target: self, action: #selector(refreshMetadata))
        let artworkButtons = NSStackView(views: [mediaButton, refreshButton])
        artworkButtons.orientation = .horizontal
        artworkButtons.spacing = 8

        outlookHint.font = .systemFont(ofSize: 10)
        outlookHint.textColor = .tertiaryLabelColor
        outlookHint.preferredMaxLayoutWidth = 400
        descriptionLabel.font = .systemFont(ofSize: 11)
        descriptionLabel.textColor = .secondaryLabelColor
        descriptionLabel.maximumNumberOfLines = 9
        descriptionLabel.lineBreakMode = .byTruncatingTail
        descriptionLabel.preferredMaxLayoutWidth = 400

        mappingStack.orientation = .vertical
        mappingStack.alignment = .leading
        mappingStack.spacing = 8
        mappingStack.translatesAutoresizingMaskIntoConstraints = false

        controlsStack.orientation = .vertical
        controlsStack.alignment = .leading
        controlsStack.spacing = 8
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsSummaryLabel.font = .systemFont(ofSize: 11)
        controlsSummaryLabel.textColor = .secondaryLabelColor
        controlsSummaryLabel.preferredMaxLayoutWidth = 380

        mappingErrorLabel.font = .systemFont(ofSize: 11)
        mappingErrorLabel.textColor = .systemRed
        mappingErrorLabel.isHidden = true

        var rows: [[NSView]] = [
            [titleLabel],
            [subtitleLabel],
            [separator()],
            [fieldLabel(String(localized: "Title")), customTitleField],
            [fieldLabel(String(localized: "Sort as")), sortTitleField],
            [separator()],
            [fieldLabel(String(localized: "Load")), mediaPopup],
            [fieldLabel(String(localized: "File")), fileRow],
            [NSGridCell.emptyContentView, copyCheckbox],
            [NSGridCell.emptyContentView, linkedCheckbox],
            [fieldLabel(String(localized: "Cabinet sign")), marqueeField],
            [fieldLabel(String(localized: "Year")), yearField],
            [fieldLabel(String(localized: "Genre")), genrePopup],
            [genreHint],
            [fieldLabel(String(localized: "Compatibility")), outlookLabel],
            [outlookHint],
            [descriptionLabel],
            [separator()],
            [fieldLabel(String(localized: "Artwork")), artworkPopup],
            [fieldLabel(String(localized: "Match as")), matchRow],
            [NSGridCell.emptyContentView, matchedLinkButton],
            [artworkButtons],
            [hintLabel(String(localized: "Match as: a title, disc serial or MAME set name. Find Match searches the sources by name."))],
            [separator()],
            [autoControllersCheckbox],
            [detectedLabel],
            [mappingStack],
            [controlsStack],
        ]
        // Two columns of controller kind checkboxes.
        let kinds = ControllerKind.allCases
        var index = 0
        while index < kinds.count {
            var row: [NSView] = [kindCheckbox(kinds[index])]
            if index + 1 < kinds.count {
                row.append(kindCheckbox(kinds[index + 1]))
            } else {
                row.append(NSGridCell.emptyContentView)
            }
            rows.append(row)
            index += 2
        }
        showChangesHint()
        rows.append([changesHint])

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 9
        grid.columnSpacing = 12
        grid.translatesAutoresizingMaskIntoConstraints = false
        mediaRow = grid.cell(for: mediaPopup)?.row
        copyRow = grid.cell(for: copyCheckbox)?.row
        linkedRow = grid.cell(for: linkedCheckbox)?.row
        marqueeRow = grid.cell(for: marqueeField)?.row
        outlookRows = [outlookLabel, outlookHint].compactMap { grid.cell(for: $0)?.row }
        form.addSubview(grid)
        let scrolling = VerticalScrollContainer(content: form)
        scrolling.frame = contentView.bounds
        contentView.addSubview(scrolling)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: form.topAnchor, constant: 18),
            grid.leadingAnchor.constraint(equalTo: form.leadingAnchor, constant: 18),
            grid.trailingAnchor.constraint(equalTo: form.trailingAnchor, constant: -18),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: form.bottomAnchor, constant: -16),
        ])
    }

    private func configureTitleField(
        _ field: NSTextField,
        id: NSUserInterfaceItemIdentifier,
        accessibilityLabel: String,
        help: String,
        onEndEditing: @escaping () -> Void
    ) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        field.delegate = self
        field.identifier = id
        field.toolTip = help
        field.setAccessibilityLabel(accessibilityLabel)
        field.setAccessibilityHelp(help)
        textEditHandlers[id] = onEndEditing
    }

    private func fieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.alignment = .right
        return label
    }

    private func hintLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .tertiaryLabelColor
        return label
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    private func kindCheckbox(_ kind: ControllerKind) -> NSButton {
        let checkbox = NSButton(checkboxWithTitle: kind.label, target: self, action: #selector(controllerToggled))
        kindCheckboxes[kind] = checkbox
        return checkbox
    }

    // MARK: - Saving

    private func save(_ mutate: (inout GameInfoOverrides) -> Void) {
        guard !isLoading, let game else { return }
        var override = overrides.overrides(for: game.id)
        mutate(&override)
        overrides.set(override, for: game.id)
    }

    /// Runs the handler registered for the field that finished editing.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let identifier = (obj.object as? NSTextField)?.identifier else { return }
        textEditHandlers[identifier]?()
    }

    /// Stores the custom title, then shows the game under it: the header,
    /// and the sort title's placeholder (what it now sorts as).
    private func saveCustomTitle() {
        guard !isLoading, let game else { return }
        let title = GameInfoText.customTitleOverride(fromText: customTitleField.stringValue, ownTitle: game.title)
        if title != overrides.overrides(for: game.id).customTitle {
            save { $0.customTitle = title }
        }
        retitle(game)
    }

    private func saveSortTitle() {
        guard !isLoading, let game else { return }
        let sortTitle = GameInfoText.sortTitleOverride(fromText: sortTitleField.stringValue, displayTitle: game.displayTitle)
        if sortTitle != overrides.overrides(for: game.id).sortTitle {
            save { $0.sortTitle = sortTitle }
        }
        retitle(game)
    }

    /// Re-reads the stored titles into the presented game and its fields.
    private func retitle(_ game: GameDefinition) {
        let override = overrides.overrides(for: game.id)
        let retitled = game.titled(override.customTitle, sortTitle: override.sortTitle)
        self.game = retitled
        isLoading = true
        defer { isLoading = false }
        populateHeader(retitled)
        populateTitles(retitled, override: override)
    }

    private func saveMarquee() {
        let text = GameInfoText.marqueeOverride(fromText: marqueeField.stringValue)
        save { $0.marqueeText = text }
    }

    private func saveYear() {
        let year = GameInfoText.yearOverride(fromText: yearField.stringValue)
        save { $0.year = year }
    }

    /// Writes the edited pair into the per-game mapping store. Both empty
    /// clears the override for that kind; otherwise the pair must pass the
    /// same validation as Preferences. An invalid pair is not saved: the
    /// stored assignment stays in effect, the typed text stays put so it
    /// can be corrected, and the validation error is shown under the rows.
    private func saveMapping(_ row: MappingRow) {
        guard !isLoading, let game else { return }
        do {
            let mapping = try GameInfoDeviceMapping.updated(
                gameMappings.mapping(for: game.shortName),
                kind: row.kind,
                player1Text: row.player1Field.stringValue,
                player2Text: row.player2Field.stringValue
            )
            gameMappings.set(mapping, for: game.shortName)
            showMappingError(nil)
        } catch {
            NSSound.beep()
            showMappingError(error.localizedDescription)
        }
    }

    /// Pins the game to one artwork source (or back to the priority
    /// order) and fetches its artwork again under the new choice.
    @objc private func artworkSourceChanged() {
        let agentID = artworkPopup.selectedItem?.representedObject as? String
        save { $0.artworkAgentID = agentID }
        refreshMetadata()
    }

    private func saveMatchName() {
        guard let game else { return }
        let name = GameInfoText.matchNameOverride(fromText: matchField.stringValue)
        guard name != overrides.overrides(for: game.id).matchName else { return }
        // A typed name is not the entry Find Match chose.
        save {
            $0.matchName = name
            $0.matchedEntry = nil
        }
        showMatchedEntry(nil)
        refreshMetadata()
    }

    /// Lets the user search the sources by name; the entry they pick
    /// becomes the match, with the artwork pinned to the source that
    /// knows it.
    @objc private func findMatch() {
        guard let game else { return }
        let chooser = MatchSearchController(
            gameTitle: game.displayTitle,
            initialQuery: GameInfoText.matchSearchQuery(for: game, matchName: overrides.overrides(for: game.id).matchName),
            search: { [metadataEditor] text in metadataEditor.searchMatches(text, for: game) },
            links: links,
            onChoose: { [weak self] candidate in self?.use(candidate, for: game) }
        )
        window?.beginSheet(NSWindow(contentViewController: chooser))
    }

    private func use(_ candidate: MatchCandidate, for game: GameDefinition) {
        guard self.game?.id == game.id else { return }
        save {
            $0.matchName = candidate.matchName
            $0.artworkAgentID = candidate.agentID
            $0.matchedEntry = candidate.matchedEntry
        }
        isLoading = true
        populateArtwork(game, override: overrides.overrides(for: game.id))
        isLoading = false
        refreshMetadata()
    }

    private func showMatchedEntry(_ entry: MatchedEntry?) {
        matchedLinkButton.isHidden = entry == nil
        guard let entry else { return }
        let text = String(localized: "Matched: \(entry.title) · \(entry.sourceName)") + (entry.link == nil ? "" : " ↗")
        matchedLinkButton.attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: entry.link == nil ? NSColor.secondaryLabelColor : NSColor.linkColor,
            .font: NSFont.systemFont(ofSize: 11),
        ])
        matchedLinkButton.toolTip = entry.link?.absoluteString
        matchedLinkButton.isEnabled = entry.link != nil
    }

    @objc private func openMatchedEntry() {
        guard let game, let link = overrides.overrides(for: game.id).matchedEntry?.link else { return }
        links.open(link)
    }

    @objc private func refreshMetadata() {
        guard !isLoading, let game else { return }
        metadataEditor.refreshMetadata(for: game)
    }

    /// Shows the pictures of the game in their slots, and every image the
    /// sources have to drag there.
    @objc private func editMedia() {
        guard let game, let window else { return }
        let model = GameMediaModel(game: game, editor: metadataEditor, files: files)
        let height = GameMediaView.height(onScreenOf: visibleScreen(window)?.height)
        let hosting = NSHostingController(rootView: GameMediaView(model: model, height: height) { [weak self] in
            guard let window = self?.window, let sheet = window.attachedSheet else { return }
            window.endSheet(sheet)
        })
        window.beginSheet(NSWindow(contentViewController: hosting))
    }

    /// Boots another disc or copy of the game from now on; the listing,
    /// its artwork and its settings stay the game's own.
    @objc private func mediaChanged() {
        let path = mediaPopup.selectedItem?.representedObject as? String
        save { $0.mediaPath = path }
        populateFile()
    }

    /// Back at what the platform does, the game follows it again.
    @objc private func copyToggled() {
        guard let game else { return }
        let copies = copyCheckbox.state == .on
        save { $0.copiesToLocal = copies == copiesRemoteGames(game.consoleKey) ? nil : copies }
    }

    @objc private func linkedToggled() {
        save { $0.playsLinked = linkedCheckbox.state == .on ? nil : false }
    }

    @objc private func showInFinder() {
        loadedFileURL.map(fileRevealer.reveal)
    }

    @objc private func genreChanged() {
        let selected: String? = genrePopup.selectedItem?.representedObject as? String
        save { $0.genre = selected }
    }

    @objc private func controllerToggled() {
        var kinds: Set<ControllerKind> = []
        for (kind, checkbox) in kindCheckboxes where checkbox.state == .on {
            kinds.insert(kind)
        }
        save { $0.controllerKinds = kinds }
    }

    @objc private func autoControllersToggled() {
        let manual = autoControllersCheckbox.state == .off
        for (_, checkbox) in kindCheckboxes {
            checkbox.isEnabled = manual
        }
        guard let game else { return }
        if manual, overrides.overrides(for: game.id).controllerKinds == nil {
            // First switch to manual: prefill with the detected kinds.
            for (kind, checkbox) in kindCheckboxes {
                checkbox.state = game.controllerKinds.contains(kind) ? .on : .off
            }
        }
        if manual {
            controllerToggled()
        } else {
            save { $0.controllerKinds = nil }
        }
    }
}
