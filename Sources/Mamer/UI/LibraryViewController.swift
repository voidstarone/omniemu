import AppKit

/// The library browser: filter sidebar, game grid, status bar.
/// One instance lives in the main window; a second instance can be hosted
/// inside the cabinet. Both share the same GameLibrary.
@MainActor
final class LibraryViewController: GameGridViewController, LibrarySearchFocusing, NSMenuItemValidation, NSMenuDelegate {
    private let sidebar = FilterSidebarView()
    private let scrollView = NSScrollView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let overlayLabel = NSTextField(labelWithString: "")
    private let scanBar: LibraryScanProgressBar
    private let links: LinkOpening

    /// Called when the cabinet toggle button is pressed.
    var onCabinetToggle: (() -> Void)?

    /// Retained while open so the panel survives beyond the menu action.
    private var infoPanel: GameInfoPanelController?
    private let gameMappings: MAMEGameMappingStore
    /// Supplies the current system-wide MAME assignments each time Get Info
    /// is presented, so its placeholders follow Preferences saves. Defaults
    /// to the value passed at init.
    var systemMappingsProvider: () -> MAMEMappingConfig
    /// The global MAME port overrides Get Info shows as what a game's
    /// unlisted ports fall back to.
    var globalPorts: MAMEPortOverrides
    /// What a platform does with games on network drives, for Get Info.
    var copiesRemoteGames: (_ consoleKey: String) -> Bool = { _ in false }
    /// Opens the pad layout editor from Get Info.
    private let padLayouts: PadLayoutPresenter?
    /// Artwork and metadata actions behind the Get Info panel.
    private let metadataEditor: GameMetadataEditing
    /// Shows game files in the Finder (context menu, Library menu, Get Info).
    private let fileRevealer: FileRevealing
    /// Whether a game's file is on a network share.
    private let isRemoteGame: (URL) -> Bool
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
                fileRevealer: fileRevealer,
                systemMappingsProvider: { [weak self] in
                    self?.systemMappingsProvider() ?? MAMEMappingConfig()
                },
                globalPortsProvider: { [weak self] in
                    self?.globalPorts ?? MAMEPortOverrides()
                },
                padLayouts: padLayouts,
                copiesRemoteGames: { [weak self] in self?.copiesRemoteGames($0) ?? false },
                isRemote: isRemoteGame,
                links: links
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
        systemMappingsProvider: (() -> MAMEMappingConfig)? = nil,
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        padLayouts: PadLayoutPresenter? = nil,
        fileRevealer: FileRevealing,
        isRemoteGame: @escaping (URL) -> Bool,
        scanProgress: LibraryScanProgress? = nil,
        accessibility: AccessibilityReading,
        links: LinkOpening,
        notifications: NotificationCenter
    ) {
        scanBar = LibraryScanProgressBar(accessibility: accessibility)
        self.links = links
        self.metadataEditor = metadataEditor
        self.fileRevealer = fileRevealer
        self.isRemoteGame = isRemoteGame
        self.gameMappings = gameMappings
        self.globalPorts = globalPorts
        self.padLayouts = padLayouts
        if let systemMappingsProvider {
            self.systemMappingsProvider = systemMappingsProvider
        } else {
            self.systemMappingsProvider = { systemMappings }
        }
        super.init(
            library: library, favorites: favorites, artworkLoader: artworkLoader, scanProgress: scanProgress,
            accessibility: accessibility, notifications: notifications
        )
        artworkObserver = notifications.addObserver(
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
            notifications.removeObserver(artworkObserver)
            self.artworkObserver = nil
        }
        super.tearDown()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        // Files and folders dragged from the Finder become games.
        let root = FileDropView()
        root.canAccept = { [weak self] urls in
            guard let self else { return false }
            return urls.contains { !self.library.emulators(accepting: $0).isEmpty }
        }
        root.onDrop = { [weak self] urls in
            self?.importDropped(urls) ?? false
        }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 1).cgColor
        view = root

        // Sidebar.
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.onFilterChange = { [weak self] in self?.applyFilter() }
        sidebar.onScanConsole = { [weak self] key in self?.library.scan(consoleKey: key) }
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
        // Fills the row, and is the first to give way in a narrow window.
        statusLabel.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right

        // The stack view closes the gap while the scan bar is hidden.
        let statusRow = NSStackView(views: [statusLabel, scanBar, countLabel])
        statusRow.spacing = 16
        statusRow.distribution = .fill
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(statusRow)

        // Grid.
        installCollectionView(
            in: scrollView,
            tileStyle: .desktop,
            sectionInset: NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20),
            interitemSpacing: 18,
            lineSpacing: 22,
            background: NSColor(calibratedWhite: 0.09, alpha: 1)
        )
        let contextMenu = NSMenu()
        contextMenu.delegate = self
        collectionView.menu = contextMenu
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

        let cabinetButton = NSButton(title: String(localized: "Cabinet Mode"), target: self, action: #selector(cabinetTapped))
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

            statusRow.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusRow.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -12),
            statusRow.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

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

    override func scanSummaryDidChange(_ summary: LibraryScanSummary) {
        scanBar.render(LibraryScanProgressText.bar(for: summary))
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
        statusLabel.stringValue = LibraryStatusLine.text(selected: selectedGame)
    }

    // MARK: - Actions

    @objc private func cabinetTapped() {
        onCabinetToggle?()
    }

    @objc func launchSelectedGame(_ sender: Any?) {
        launchSelected()
    }

    /// Escape drops the selection, so menu actions mean the whole library.
    override func cancelOperation(_ sender: Any?) {
        guard selectedGame != nil else {
            nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
            return
        }
        clearSelection()
    }

    func clearSelection() {
        collectionView.selectionIndexPaths = []
        selectionDidChange()
    }

    @objc func toggleFavorite(_ sender: Any?) {
        toggleFavoriteSelected()
    }

    /// Library > Remove from Library: only games that were dragged in;
    /// scanned games come and go with their directories.
    @objc func removeFromLibrary(_ sender: Any?) {
        guard let game = selectedGame, game.isManual else { return }
        library.removeManualGame(game)
    }

    /// Library > Show in Finder: the file the game boots, or the nearest
    /// folder above it when the file has moved since the last scan.
    @objc func showInFinder(_ sender: Any?) {
        guard let game = selectedGame else { return }
        fileRevealer.reveal(game.mediaURL)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(removeFromLibrary(_:)):
            return selectedGame?.isManual == true
        case #selector(showInFinder(_:)):
            return selectedGame.map { fileRevealer.canReveal($0.mediaURL) } ?? false
        default:
            return true
        }
    }

    // MARK: - Context menu

    /// Right-clicking a tile selects it, as in the Finder, and offers the
    /// Library menu's game actions; empty space offers none.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let event = collectionView.window?.currentEvent,
              let indexPath = collectionView.indexPathForItem(at: collectionView.convert(event.locationInWindow, from: nil)),
              indexPath.item < visibleGames.count
        else { return }
        if collectionView.selectionIndexPaths != [indexPath] {
            collectionView.selectionIndexPaths = [indexPath]
            selectionDidChange()
        }
        let game = visibleGames[indexPath.item]
        let items: [NSMenuItem?] = [
            contextItem(String(localized: "Launch Game"), #selector(launchSelectedGame(_:))),
            contextItem(game.isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"), #selector(toggleFavorite(_:))),
            nil,
            contextItem(String(localized: "Get Info"), #selector(showGameInfo(_:))),
            contextItem(String(localized: "Show in Finder"), #selector(showInFinder(_:))),
        ] + (game.isManual ? [nil, contextItem(String(localized: "Remove from Library"), #selector(removeFromLibrary(_:)))] : [])
        for item in items {
            menu.addItem(item ?? .separator())
        }
    }

    private func contextItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    // MARK: - Dropped files

    /// Adds dropped files as games. Files more than one emulator runs ask
    /// which one, once per kind of file; files none runs are reported.
    /// The asking happens after the drop returns, so the Finder drag is
    /// not held open by a modal alert.
    private func importDropped(_ urls: [URL]) -> Bool {
        let plan = ManualImportPlan(urls: urls) { [library] in library.emulators(accepting: $0) }
        guard !plan.isEmpty else { return false }
        DispatchQueue.main.async { [weak self] in
            self?.carryOut(plan)
        }
        return true
    }

    private func carryOut(_ plan: ManualImportPlan) {
        for batch in plan.batches {
            guard let emulatorID = batch.needsChoice ? chooseEmulator(for: batch) : batch.emulators.first?.id else {
                continue
            }
            if batch.installs {
                install(batch.urls, emulatorID: emulatorID)
            } else {
                library.addManualMedia(batch.urls, emulatorID: emulatorID)
            }
        }
        if !plan.unsupported.isEmpty {
            let alert = NSAlert()
            alert.messageText = String(localized: "No configured emulator runs these files")
            alert.informativeText = plan.unsupported.map(\.lastPathComponent).joined(separator: "\n")
            alert.runModal()
        }
    }

    /// Dropped packages install into the emulator after a confirmation;
    /// a game they hold lists once the install finished.
    private func install(_ packages: [URL], emulatorID: String) {
        let name = library.emulators(accepting: packages[0]).first { $0.id == emulatorID }?.displayName ?? emulatorID
        let alert = NSAlert()
        alert.messageText = String(localized: "Install into \(name)?")
        alert.informativeText = packages.map(\.lastPathComponent).joined(separator: "\n")
            + "\n\n" + String(localized: "\(name) opens while it installs and closes when done. Licences (.rap) next to a package are copied too.")
        alert.addButton(withTitle: String(localized: "Install"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        library.installPackages(packages, emulatorID: emulatorID) { [weak self] reports in
            self?.reportInstalls(reports, emulatorName: name)
        }
    }

    /// The library game a package belongs to, by title ID ("BCES00001"
    /// matches the serial "BCES-00001").
    private func libraryTitle(forTitleID titleID: String?) -> String? {
        guard let titleID else { return nil }
        let wanted = titleID.replacingOccurrences(of: "-", with: "").uppercased()
        return library.entries.first { game in
            game.serial.map { $0.replacingOccurrences(of: "-", with: "").uppercased() } == wanted
        }?.displayTitle
    }

    private func reportInstalls(_ reports: [GameLibrary.PackageInstallReport], emulatorName: String) {
        var lines: [String] = []
        var failed = false
        for report in reports {
            switch report.result {
            case .success(let outcome):
                lines.append(PackageInstallSummary.text(
                    for: outcome,
                    gameTitle: libraryTitle(forTitleID: outcome.package.titleID),
                    emulatorName: emulatorName
                ))
            case .failure(let error):
                failed = true
                lines.append(error.localizedDescription)
            }
        }
        let alert = NSAlert()
        alert.alertStyle = failed ? .warning : .informational
        alert.messageText = failed ? String(localized: "\(emulatorName) could not install everything") : String(localized: "Installed into \(emulatorName)")
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.runModal()
    }

    /// Asks which emulator runs a batch; nil when cancelled.
    private func chooseEmulator(for batch: ManualImportPlan.Batch) -> String? {
        let alert = NSAlert()
        alert.messageText = batch.urls.count == 1
            ? String(localized: "Which emulator should run this game?")
            : String(localized: "Which emulator should run these games?")
        alert.informativeText = batch.urls.map(\.lastPathComponent).joined(separator: "\n")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        for emulator in batch.emulators {
            popup.addItem(withTitle: emulator.displayName)
            popup.lastItem?.representedObject = emulator.id
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popup.selectedItem?.representedObject as? String
    }

    /// Library > Search: puts the keyboard in the sidebar's search field.
    @objc func focusSearch(_ sender: Any?) {
        sidebar.focusSearch()
    }
}
