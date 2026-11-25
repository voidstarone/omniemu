import AppKit

/// The library browser: filter sidebar, game grid, status bar.
/// One instance lives in the main window; a second instance can be hosted
/// inside the cabinet. Both share the same GameLibrary.
@MainActor
final class LibraryViewController: GameGridViewController {
    private let sidebar = FilterSidebarView()
    private let scrollView = NSScrollView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let overlayLabel = NSTextField(labelWithString: "")

    /// Called when the cabinet toggle button is pressed.
    var onCabinetToggle: (() -> Void)?

    /// Retained while open so the panel survives beyond the menu action.
    private var infoPanel: GameInfoPanelController?
    private let gameMappings: MAMEGameMappingStore
    private let systemMappings: MAMEMappingConfig

    /// Opens (or refocuses) the Get Info panel for the selected game.
    @objc func showGameInfo(_ sender: Any?) {
        guard let game = selectedGame else { return }
        if infoPanel == nil {
            infoPanel = GameInfoPanelController(
                overrides: library.infoOverrides,
                gameMappings: gameMappings,
                systemMappings: systemMappings
            )
        }
        infoPanel?.present(game: game)
    }

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        gameMappings: MAMEGameMappingStore,
        systemMappings: MAMEMappingConfig
    ) {
        self.gameMappings = gameMappings
        self.systemMappings = systemMappings
        super.init(library: library, favorites: favorites, artworkLoader: artworkLoader)
        NotificationCenter.default.addObserver(self, selector: #selector(artworkArrived(_:)), name: .artworkDownloaded, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 1).cgColor
        view = root

        // Sidebar.
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.onFilterChange = { [weak self] in self?.applyFilter() }
        root.addSubview(sidebar)

        // Status bar.
        let statusBar = NSView()
        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusBar)

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(statusLabel)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(countLabel)

        // Grid.
        installCollectionView(
            in: scrollView,
            itemSize: NSSize(width: 264, height: 228),
            sectionInset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16),
            interitemSpacing: 12,
            lineSpacing: 12,
            background: NSColor(calibratedWhite: 0.09, alpha: 1)
        )
        root.addSubview(scrollView)

        // Overlay for empty/scanning state.
        overlayLabel.font = .systemFont(ofSize: 16, weight: .medium)
        overlayLabel.textColor = .secondaryLabelColor
        overlayLabel.alignment = .center
        overlayLabel.isHidden = true
        overlayLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(overlayLabel)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(divider)

        let cabinetButton = NSButton(title: "Cabinet Mode", target: self, action: #selector(cabinetTapped))
        cabinetButton.bezelStyle = .rounded
        cabinetButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cabinetButton)

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 250),

            cabinetButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            cabinetButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            cabinetButton.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -12),

            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            statusBar.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 30),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),

            countLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -12),
            countLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            scrollView.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            overlayLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            overlayLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])

        bindToLibrary()
    }

    /// Reload only the cell whose artwork arrived; a full reloadData per
    /// downloaded image made the grid flash and drop selection.
    @objc private func artworkArrived(_ note: Notification) {
        guard let userInfo = note.userInfo,
              let emulator = userInfo["emulator"] as? String,
              let name = userInfo["name"] as? String,
              let index = visibleGames.firstIndex(where: { $0.emulatorID == emulator && $0.shortName == name }) else {
            return
        }
        collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
    }

    override func libraryDidChange() {
        if library.isScanning && library.entries.isEmpty {
            overlayLabel.stringValue = "Scanning game library…"
            overlayLabel.isHidden = false
        } else if library.entries.isEmpty {
            overlayLabel.stringValue = "No games found. Add rom directories in config.plist."
            overlayLabel.isHidden = false
        } else {
            // Cached entries stay visible while a background scan runs.
            overlayLabel.isHidden = true
        }
        reloadSidebar()
        applyFilter()
    }

    override func favoritesDidChange() {
        reloadSidebar()
        applyFilter()
    }

    /// Rebuilds the sidebar facet stacks (options and counts). Called only
    /// when the library or favorites change so checkboxes never reshuffle
    /// while the user is selecting around.
    private func reloadSidebar() {
        sidebar.reload(facets: library.filterFacets)
    }

    func applyFilter() {
        let previous = selectedGame
        var filter = sidebar.filter
        filter.search = sidebar.searchText
        setVisibleGames(library.filtered(filter), restoringSelectionOf: previous)
        countLabel.stringValue = "\(visibleGames.count) games"
        updateStatus(selected: selectedGame)
    }

    override func selectionDidChange() {
        updateStatus(selected: selectedGame)
    }

    private func updateStatus(selected: GameDefinition?) {
        if let selected {
            var parts = [selected.title]
            if let year = selected.year, !year.isEmpty { parts.append("(\(year))") }
            if let pub = selected.publisher, !pub.isEmpty { parts.append(pub) }
            statusLabel.stringValue = parts.joined(separator: "  ")
        } else {
            statusLabel.stringValue = library.isScanning ? "Scanning…" : "Select a game"
        }
        onSelectionChange?(selected)
    }

    // MARK: - Actions

    @objc private func cabinetTapped() {
        onCabinetToggle?()
    }

    @objc private func gunModeToggled(_ sender: NSButton) {
        lightGunMode = sender.state == .on
    }

    /// True when launches from this view should pass light gun config.
    private(set) var lightGunMode = false

    override var launchLightGuns: Bool { lightGunMode }

    @objc func launchSelectedGame(_ sender: Any?) {
        launchSelected()
    }

    @objc func toggleFavorite(_ sender: Any?) {
        toggleFavoriteSelected()
    }
}
