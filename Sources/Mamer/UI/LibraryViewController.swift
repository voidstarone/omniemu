import AppKit

/// The library browser: filter sidebar, game grid, status bar.
/// One instance lives in the main window; a second instance can be hosted
/// inside the cabinet. Both share the same GameLibrary.
@MainActor
final class LibraryViewController: GameGridViewController, LibrarySearchFocusing {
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
    /// Supplies the current system-wide MAME assignments each time Get Info
    /// is presented, so its placeholders follow Preferences saves. Defaults
    /// to the value passed at init.
    var systemMappingsProvider: () -> MAMEMappingConfig
    /// Artwork and metadata actions behind the Get Info panel.
    private let metadataEditor: GameMetadataEditing
    /// Token for the artwork notification this class registers; removed in
    /// `tearDown()`.
    private var artworkObserver: (any NSObjectProtocol)?

    /// Opens (or refocuses) the Get Info panel for the selected game.
    @objc func showGameInfo(_ sender: Any?) {
        guard let game = selectedGame else { return }
        if infoPanel == nil {
            infoPanel = GameInfoPanelController(
                overrides: library.infoOverrides,
                metadataEditor: metadataEditor,
                gameMappings: gameMappings,
                systemMappingsProvider: { [weak self] in
                    self?.systemMappingsProvider() ?? MAMEMappingConfig()
                }
            )
        }
        infoPanel?.present(game: game)
    }

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        metadataEditor: GameMetadataEditing,
        gameMappings: MAMEGameMappingStore,
        systemMappings: MAMEMappingConfig,
        systemMappingsProvider: (() -> MAMEMappingConfig)? = nil
    ) {
        self.metadataEditor = metadataEditor
        self.gameMappings = gameMappings
        if let systemMappingsProvider {
            self.systemMappingsProvider = systemMappingsProvider
        } else {
            self.systemMappingsProvider = { systemMappings }
        }
        super.init(library: library, favorites: favorites, artworkLoader: artworkLoader)
        artworkObserver = NotificationCenter.default.addObserver(
            forName: .artworkDownloaded,
            object: nil,
            queue: .main
        ) { [weak self] note in
            // Only Sendable values cross into the main-actor call.
            guard let emulator = note.userInfo?["emulator"] as? String,
                  let name = note.userInfo?["name"] as? String else { return }
            MainActor.assumeIsolated {
                self?.artworkArrived(emulator: emulator, name: name)
            }
        }
    }

    /// Removes the artwork observer registered in `init`, then the base
    /// class's own observers.
    override func tearDown() {
        if let artworkObserver {
            NotificationCenter.default.removeObserver(artworkObserver)
            self.artworkObserver = nil
        }
        super.tearDown()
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
    private func artworkArrived(emulator: String, name: String) {
        guard let index = visibleGames.firstIndex(where: { $0.emulatorID == emulator && $0.shortName == name }) else {
            return
        }
        collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
    }

    override func libraryDidChange() {
        // Cached entries stay visible while a background scan runs.
        let message = LibraryStatusLine.overlayMessage(
            isScanning: library.isScanning,
            isEmpty: library.entries.isEmpty
        )
        if let message {
            overlayLabel.stringValue = message
        }
        overlayLabel.isHidden = message == nil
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
        setVisibleGames(library.filtered(sidebar.currentFilter), restoringSelectionOf: previous)
        countLabel.stringValue = LibraryStatusLine.countText(visibleGames: visibleGames.count)
        // Reloading can change or drop the selection without a delegate
        // callback; go through the one selection hook so the status bar
        // and `onSelectionChange` stay in step.
        selectionDidChange()
    }

    /// Renders the status bar, then lets the base class notify
    /// `onSelectionChange` — the only place that callback fires from.
    override func selectionDidChange() {
        renderStatus()
        super.selectionDidChange()
    }

    /// Pure rendering of the status bar for the current selection.
    private func renderStatus() {
        statusLabel.stringValue = LibraryStatusLine.text(selected: selectedGame, isScanning: library.isScanning)
    }

    // MARK: - Actions

    @objc private func cabinetTapped() {
        onCabinetToggle?()
    }

    @objc func launchSelectedGame(_ sender: Any?) {
        launchSelected()
    }

    @objc func toggleFavorite(_ sender: Any?) {
        toggleFavoriteSelected()
    }

    /// Library > Search: puts the keyboard in the sidebar's search field.
    @objc func focusSearch(_ sender: Any?) {
        sidebar.focusSearch()
    }
}
