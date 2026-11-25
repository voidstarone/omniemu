import AppKit

/// Modeless "Get Info" panel for one game, Finder-style: edits write
/// straight into the overrides store and the library re-layers immediately.
/// Reused across games; `present(game:)` repopulates the fields.
@MainActor
final class GameInfoPanelController: NSWindowController, NSTextFieldDelegate {
    private let overrides: GameInfoOverridesStore
    /// Per-game MAME device assignments (shared with the MAME provider, so
    /// edits here reach the next launch).
    private let gameMappings: MAMEGameMappingStore
    /// System-wide assignments shown as placeholders; empty fields inherit
    /// these.
    private let systemMappings: MAMEMappingConfig
    private var game: GameDefinition?
    /// True while fields are populated from the game; suppresses saves.
    private var isLoading = false

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let yearField = NSTextField()
    private let genrePopup = NSPopUpButton()
    private let genreHint = NSTextField(labelWithString: "")
    private let autoControllersCheckbox = NSButton(checkboxWithTitle: "Use detected controllers", target: nil, action: nil)
    private let detectedLabel = NSTextField(labelWithString: "")
    private var kindCheckboxes: [ControllerKind: NSButton] = [:]
    /// MAME device rows for the presented game, built per controller kind.
    private var mappingRows: [MappingRow] = []
    private let mappingStack = NSStackView()

    private struct MappingRow {
        let kind: ControllerKind
        let player1Field: NSTextField
        let player2Field: NSTextField
    }

    init(overrides: GameInfoOverridesStore, gameMappings: MAMEGameMappingStore, systemMappings: MAMEMappingConfig) {
        self.overrides = overrides
        self.gameMappings = gameMappings
        self.systemMappings = systemMappings
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 520),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Game Info"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 400, height: 420)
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

        titleLabel.stringValue = game.title
        subtitleLabel.stringValue = "\(game.systemTitle) · \(game.emulatorID)"

        yearField.stringValue = override.year ?? ""
        yearField.placeholderString = game.year ?? "Unknown"
        yearField.delegate = self

        genrePopup.removeAllItems()
        var items = genrePopup.menu?.items ?? []
        let autoItem = NSMenuItem(title: "Auto", action: nil, keyEquivalent: "")
        autoItem.representedObject = nil
        items.append(autoItem)
        if let custom = override.genre, !GameGenre.allBuckets.contains(custom) {
            let item = NSMenuItem(title: "\(custom) (custom)", action: nil, keyEquivalent: "")
            item.representedObject = custom
            items.append(item)
        }
        for bucket in GameGenre.allBuckets {
            let item = NSMenuItem(title: bucket, action: nil, keyEquivalent: "")
            item.representedObject = bucket
            items.append(item)
        }
        genrePopup.menu?.removeAllItems()
        for item in items {
            genrePopup.menu?.addItem(item)
        }
        if let genre = override.genre,
           let index = items.firstIndex(where: { ($0.representedObject as? String) == genre }) {
            genrePopup.selectItem(at: index)
        } else {
            genrePopup.selectItem(at: 0)
        }
        genreHint.stringValue = "Metadata: \(game.genre ?? "none")"

        let manual = override.controllerKinds != nil
        autoControllersCheckbox.state = manual ? .off : .on
        for (kind, checkbox) in kindCheckboxes {
            checkbox.state = override.controllerKinds?.contains(kind) == true ? .on : .off
            checkbox.isEnabled = manual
        }
        detectedLabel.stringValue = "Detected: " + (
            game.controllerKinds.isEmpty
                ? "none"
                : game.controllerKinds.map(\.label).sorted().joined(separator: ", ")
        )

        rebuildMappingRows(for: game)

        showWindow(nil)
    }

    /// Rebuilds the MAME device rows for the presented game. Only arcade
    /// MAME games participate (software-list consoles carry their own
    /// machine-specific port tags), and only for the mapped kinds the
    /// game actually uses.
    private func rebuildMappingRows(for game: GameDefinition) {
        mappingRows = []
        for view in mappingStack.arrangedSubviews {
            mappingStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard game.emulatorID == "mame", game.consoleKey == "arcade" else { return }
        let kinds = MAMEMappingResolver.mappedKinds
            .intersection(game.controllerKinds)
            .sorted { $0.label < $1.label }
        guard !kinds.isEmpty else { return }

        mappingStack.addArrangedSubview(separator())
        mappingStack.addArrangedSubview(sectionLabel("MAME devices (empty inherits Preferences)"))
        let override = gameMappings.mapping(for: game.shortName)
        for kind in kinds {
            let p1 = deviceField()
            let p2 = deviceField()
            let system = systemMappings.assignment(for: kind)
            p1.placeholderString = system.map { String($0.player1Index) }
            p2.placeholderString = system.map { String($0.player2Index) }
            let stored = override?.assignment(for: kind)
            p1.stringValue = stored.map { String($0.player1Index) } ?? ""
            p2.stringValue = stored.map { String($0.player2Index) } ?? ""
            let row = MappingRow(kind: kind, player1Field: p1, player2Field: p2)
            mappingRows.append(row)
            mappingStack.addArrangedSubview(deviceRow(kind: kind, row: row))
        }
        mappingStack.addArrangedSubview(hintLabel("Player 1 / player 2 device number in MAME's order (lightgun devices and joysticks both start at 1)."))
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
        return PrefsLayout.labeledRow("\(kind.label) devices", controls: [row.player1Field, row.player2Field])
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor

        yearField.translatesAutoresizingMaskIntoConstraints = false
        yearField.widthAnchor.constraint(equalToConstant: 100).isActive = true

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

        mappingStack.orientation = .vertical
        mappingStack.alignment = .leading
        mappingStack.spacing = 8
        mappingStack.translatesAutoresizingMaskIntoConstraints = false

        var rows: [[NSView]] = [
            [titleLabel],
            [subtitleLabel],
            [separator()],
            [fieldLabel("Year"), yearField],
            [fieldLabel("Genre"), genrePopup],
            [genreHint],
            [separator()],
            [autoControllersCheckbox],
            [detectedLabel],
            [mappingStack],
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
        rows.append([hintLabel("Changes apply immediately and are shared with cabinet mode.")])

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 9
        grid.columnSpacing = 12
        grid.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(grid)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            grid.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            grid.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -16),
        ])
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

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === yearField {
            let text = yearField.stringValue.trimmingCharacters(in: .whitespaces)
            save { $0.year = text.isEmpty ? nil : text }
            return
        }
        if let row = mappingRows.first(where: { $0.player1Field === field || $0.player2Field === field }) {
            saveMapping(row)
        }
    }

    /// Writes the edited pair into the per-game mapping store. Both empty
    /// clears the override for that kind; otherwise both must be whole
    /// numbers (and distinct) or the fields revert to the stored values.
    private func saveMapping(_ row: MappingRow) {
        guard !isLoading, let game else { return }
        let p1Text = row.player1Field.stringValue.trimmingCharacters(in: .whitespaces)
        let p2Text = row.player2Field.stringValue.trimmingCharacters(in: .whitespaces)
        if p1Text.isEmpty && p2Text.isEmpty {
            var mapping = gameMappings.mapping(for: game.shortName) ?? MAMEGameMapping()
            mapping.set(nil, for: row.kind)
            gameMappings.set(mapping, for: game.shortName)
            return
        }
        guard let p1 = Int(p1Text), let p2 = Int(p2Text),
              p1 != p2,
              p1 >= MAMEMappingResolver.minimumIndex(for: row.kind),
              p2 >= MAMEMappingResolver.minimumIndex(for: row.kind) else {
            NSSound.beep()
            refreshMappingRow(row)
            return
        }
        var mapping = gameMappings.mapping(for: game.shortName) ?? MAMEGameMapping()
        mapping.set(MAMEDeviceAssignment(player1Index: p1, player2Index: p2), for: row.kind)
        gameMappings.set(mapping, for: game.shortName)
    }

    /// Restores one row's fields from the stored override (empty when the
    /// game inherits the system assignment).
    private func refreshMappingRow(_ row: MappingRow) {
        guard let game else { return }
        let stored = gameMappings.mapping(for: game.shortName)?.assignment(for: row.kind)
        row.player1Field.stringValue = stored.map { String($0.player1Index) } ?? ""
        row.player2Field.stringValue = stored.map { String($0.player2Index) } ?? ""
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
