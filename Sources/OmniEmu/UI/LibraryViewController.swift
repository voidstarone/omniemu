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
    /// Size of the games, in whichever view.
    let sizeSlider = NSSlider()
    private let scanBar: LibraryScanProgressBar
    private let links: LinkOpening

    /// Takes files dragged in from the Finder; nil takes none.
    var dropImporter: DropImporting?

    /// Takes games out of the library; nil removes none.
    var gameRemover: GameRemoving?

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
    var needsLocalGames: (_ consoleKey: String) -> Bool = { _ in false }
    /// Opens the pad layout editor from Get Info.
    private let padLayouts: PadLayoutPresenter?
    /// Artwork and metadata actions behind the Get Info panel.
    private let metadataEditor: GameMetadataEditing & GameMediaEditing
    /// Shows game files in the Finder (context menu, Library menu, Get Info).
    private let fileRevealer: FileRevealing
    /// Reads pictures dragged into Get Info.
    private let files: FileSystem
    /// Whether a game's file is on a network share.
    private let isRemoteGame: @Sendable (URL) -> Bool
    /// Token for the artwork notification this class registers; removed in
    /// `tearDown()`.
    private var artworkObserver: (any NSObjectProtocol)?
    /// Likewise, for the pictures on game pages.
    private var mediaObserver: (any NSObjectProtocol)?
    private let home: HomeViewController
    /// The console view; its parts show while that is the view chosen.
    let consoles: ConsoleBrowser
    private let viewModeMemory: LibraryViewModeMemory
    private(set) var viewMode: LibraryViewMode
    /// Called when the view changes or Back becomes possible or impossible.
    var onNavigationChange: (() -> Void)?
    var onSearchRequest: (() -> Void)?
    var search = "" {
        didSet {
            guard search != oldValue, isViewLoaded else { return }
            home.model.removePage()
            applyFilter()
        }
    }
    /// What the sidebar's filters and the search leave.
    private var currentFilter: FilterState { sidebar.filter(search: search) }

    /// A double-click launches a game instead of a click opening its page.
    var launchesGamesDirectly: Bool {
        get { home.model.launchesDirectly }
        set { home.model.launchesDirectly = newValue }
    }

    /// Covers on pages are boxes that can be turned round.
    var showsBoxesIn3D: Bool {
        get { home.model.showsBoxesIn3D }
        set { home.model.showsBoxesIn3D = newValue }
    }
    /// Filters the sidebar leaves out.
    var hiddenFilters: Set<SidebarFilter> {
        get { sidebar.hiddenFilters }
        set {
            guard newValue != sidebar.hiddenFilters else { return }
            sidebar.hiddenFilters = newValue
            if isViewLoaded { applyFilter() }
        }
    }
    /// Whether there is a cabinet mode to enter from here.
    var offersCabinetMode = false {
        didSet {
            infoPanel?.offersCabinetMode = offersCabinetMode
            placeCabinetButton()
        }
    }
    private let cabinetButton = NSButton()
    /// What stands or falls with the sidebar, whichever it is.
    private var sidebarViews: [NSView] = []
    private var sidebarLeading: NSLayoutConstraint?
    private static let sidebarWidth: CGFloat = 250

    /// The game whose page is open, or else the one selected in the grid.
    override var selectedGame: GameDefinition? {
        home.model.openGame ?? (viewMode.showsTiles ? super.selectedGame : nil)
    }

    /// Opens (or refocuses) the Get Info panel for the selected game.
    @objc func showGameInfo(_ sender: Any?) {
        guard let game = selectedGame else { return }
        showInfo(for: game)
    }

    func showInfo(for game: GameDefinition) {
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
                needsLocalGames: { [weak self] in self?.needsLocalGames($0) ?? false },
                isRemote: isRemoteGame,
                links: links,
                files: files,
                outlook: home.model.outlook
            )
            infoPanel?.offersCabinetMode = offersCabinetMode
        }
        infoPanel?.present(game: game)
    }

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        metadataEditor: GameMetadataEditing & GameMediaEditing,
        gameMappings: MAMEGameMappingStore,
        systemMappings: MAMEMappingConfig,
        systemMappingsProvider: (() -> MAMEMappingConfig)? = nil,
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        padLayouts: PadLayoutPresenter? = nil,
        fileRevealer: FileRevealing,
        isRemoteGame: @escaping @Sendable (URL) -> Bool,
        scanProgress: LibraryScanProgress? = nil,
        home: HomeViewController,
        consoles: ConsoleBrowser,
        viewModeMemory: LibraryViewModeMemory,
        accessibility: AccessibilityReading,
        links: LinkOpening,
        files: FileSystem,
        notifications: NotificationCenter
    ) {
        self.files = files
        scanBar = LibraryScanProgressBar(accessibility: accessibility)
        self.links = links
        self.home = home
        self.consoles = consoles
        self.viewModeMemory = viewModeMemory
        viewMode = viewModeMemory.mode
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
        home.model.actions = self
        home.model.onPageChange = { [weak self] in
            self?.selectionDidChange()
            self?.onNavigationChange?()
        }
        home.model.onPagePresenceChange = { [weak self] in self?.pagePresenceChanged() }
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
        mediaObserver = notifications.addObserver(forName: .gameMediaChanged, object: nil, queue: .main) { [weak self] note in
            guard let gameID = note.userInfo?["game"] as? String else { return }
            MainActor.assumeIsolated { self?.home.model.mediaChanged(gameID: gameID) }
        }
    }

    /// Removes the artwork observers registered in `init`, then the base
    /// class's own observers.
    override func tearDown() {
        if let artworkObserver {
            notifications.removeObserver(artworkObserver)
            self.artworkObserver = nil
        }
        if let mediaObserver {
            notifications.removeObserver(mediaObserver)
            self.mediaObserver = nil
        }
        home.tearDown()
        consoles.tearDown()
        super.tearDown()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        // Files and folders dragged from the Finder become games.
        let root = FileDropView()
        // What they are takes reading them, which waits until after the
        // drop: they may be on a slow drive.
        root.canAccept = { [weak self] urls in self?.dropImporter != nil && !urls.isEmpty }
        root.onDrop = { [weak self] in self?.importGames($0) ?? false }
        root.fill = LibraryColors.background
        view = root

        // Sidebar.
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.onFilterChange = { [weak self] in
            // The choice is about the shelves, not the open page.
            self?.home.model.removePage()
            self?.applyFilter()
        }
        sidebar.onScanConsole = { [weak self] key in self?.library.scan(consoleKey: key) }
        root.addSubview(sidebar)
        root.addSubview(consoles.listView)
        wireConsoles()

        // Status bar.
        let statusBar = FilledView(fill: LibraryColors.statusBar)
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

        sizeSlider.minValue = GameTileScale.range.lowerBound
        sizeSlider.maxValue = GameTileScale.range.upperBound
        sizeSlider.doubleValue = viewModeMemory.tileScale
        sizeSlider.controlSize = .small
        sizeSlider.target = self
        sizeSlider.action = #selector(changeTileSize(_:))
        sizeSlider.toolTip = String(localized: "Size")
        sizeSlider.setAccessibilityLabel(sizeSlider.toolTip)
        sizeSlider.widthAnchor.constraint(equalToConstant: 100).isActive = true

        // The stack view closes the gap while the scan bar is hidden.
        let statusRow = NSStackView(views: [statusLabel, scanBar, countLabel, sizeSlider])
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
            background: LibraryColors.background
        )
        let contextMenu = NSMenu()
        contextMenu.delegate = self
        collectionView.menu = contextMenu
        root.addSubview(scrollView)

        root.addSubview(consoles.emptyView)

        addChild(home)
        home.view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(home.view)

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

        cabinetButton.title = String(localized: "Cabinet Mode")
        cabinetButton.target = self
        cabinetButton.action = #selector(cabinetTapped)
        cabinetButton.bezelStyle = .rounded
        cabinetButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cabinetButton)

        sidebarViews = [divider]
        let sidebarLeading = sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor)
        self.sidebarLeading = sidebarLeading
        let covering = [(consoles.listView, sidebar), (consoles.emptyView, scrollView)] as [(NSView, NSView)]
        NSLayoutConstraint.activate(covering.flatMap { Self.constraints(placing: $0, over: $1) } + [
            sidebarLeading,
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),

            cabinetButton.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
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

            home.view.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            home.view.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            home.view.topAnchor.constraint(equalTo: scrollView.topAnchor),
            home.view.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            overlayLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            overlayLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])

        applyTileScale()
        showCurrentView()
        placeSidebar()
        bindToLibrary()
    }

    private static func constraints(placing view: NSView, over other: NSView) -> [NSLayoutConstraint] {
        [
            view.topAnchor.constraint(equalTo: other.topAnchor),
            view.leadingAnchor.constraint(equalTo: other.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: other.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ]
    }

    private func wireConsoles() {
        consoles.onChange = { [weak self] in
            guard let self, viewMode.listsConsoles else { return }
            home.model.removePage()
            applyFilter()
        }
        consoles.listView.onScanConsole = { [weak self] in self?.library.scan(consoleKey: $0) }
        consoles.emptyView.onDropGames = { [weak self] in self?.importGames($0) ?? false }
    }

    private func select(_ game: GameDefinition?) {
        let index = game.flatMap { game in visibleGames.firstIndex { $0.id == game.id } }
        collectionView.selectionIndexPaths = Set([index.map { IndexPath(item: $0, section: 0) }].compactMap { $0 })
        selectionDidChange()
    }

    @objc private func changeTileSize(_ sender: NSSlider) {
        viewModeMemory.tileScale = sender.doubleValue
        applyTileScale()
    }

    private func applyTileScale() {
        tileScale = viewModeMemory.tileScale
        home.model.tileScale = viewModeMemory.tileScale
    }

    /// Reload only the cell whose artwork arrived; a full reloadData per
    /// downloaded image made the grid flash and drop selection.
    private func artworkArrived(emulator: String, name: String) {
        home.model.reloadArtwork()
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
        reloadSidebar()
        showOverlay()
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
        consoles.reload(from: library)
    }

    func applyFilter() {
        let previous = selectedGame
        let games = viewMode.listsConsoles ? consoles.games(in: library, search: search) : library.filtered(currentFilter)
        setVisibleGames(games, restoringSelectionOf: previous)
        if viewMode.listsConsoles {
            consoles.renderEmptyView()
            showCurrentView()
        }
        updateHome()
        countLabel.stringValue = LibraryStatusLine.countText(visibleGames: visibleGames.count)
        // Reloading can change or drop the selection without a delegate
        // callback; go through the one selection hook so the status bar
        // and `onSelectionChange` stay in step.
        selectionDidChange()
        onNavigationChange?()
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

    // MARK: - Views

    /// The shelves are built for Home only; pages open from either view.
    private func updateHome() {
        let filter = currentFilter
        home.model.show(
            visibleGames, emptyConsoles: consoles.emptyConsoles.filter {
                library.shows(consoleKey: $0.key) && filter.admitsEmpty(consoleKey: $0.key)
            },
            withShelves: viewMode == .home
        )
    }

    /// Over tiles, the Home view is there for the page alone.
    private func pagePresenceChanged() {
        guard isViewLoaded, viewMode.showsTiles else { return }
        let hasPage = home.model.page != nil
        let window = view.window
        // Only the page's own focus is handed back: a search that closes the
        // page keeps the keyboard.
        let returnsFocus = !hasPage && window?.firstResponder === home.view
        showCurrentView()
        if hasPage {
            window?.makeFirstResponder(home.view)
        } else if returnsFocus {
            window?.makeFirstResponder(currentKeyView)
        }
    }

    /// In the console view a click only selects, as in OpenEmu.
    private var clickOpensPage: Bool { !launchesGamesDirectly && !viewMode.listsConsoles }

    override func gameClicked(_ game: GameDefinition, on cell: GameCellView) {
        guard clickOpensPage else { return }
        openPage(of: game, from: cell)
    }

    override func gameDoubleClicked(_ game: GameDefinition) {
        guard !clickOpensPage else { return }
        super.gameDoubleClicked(game)
    }

    private func openPage(of game: GameDefinition, from cell: GameCellView) {
        var source = cell.artworkFrame(in: home.view)
        // SwiftUI measures from the top.
        source.origin.y = home.view.bounds.height - source.maxY
        // The grid shows the cover alone; its case appears around it.
        source = home.model.packaging(for: game, cover: cell.artwork).outerRect(aroundCover: source)
        home.model.open(game, tileID: "grid/\(game.id)", source: source, cover: cell.artwork)
    }

    @objc func showGamePage(_ sender: Any?) {
        guard let indexPath = collectionView.selectionIndexPaths.first, indexPath.item < visibleGames.count else { return }
        let game = visibleGames[indexPath.item]
        if !scrollView.isHidden, let cell = collectionView.item(at: indexPath) as? GameCellView {
            openPage(of: game, from: cell)
        } else {
            // No tile to fly from: the list shows none.
            let middle = CGPoint(x: home.view.bounds.midX, y: home.view.bounds.midY)
            home.model.open(game, tileID: "list/\(game.id)", source: CGRect(origin: middle, size: .zero).insetBy(dx: -45, dy: -60), cover: nil)
        }
    }

    private func showCurrentView() {
        let isEmptyConsole = viewMode.listsConsoles && consoles.isEmpty
        scrollView.isHidden = !viewMode.showsTiles || isEmptyConsole
        consoles.emptyView.isHidden = !isEmptyConsole
        for view in [scrollView, consoles.emptyView] {
            view.setAccessibilityHidden(home.model.page != nil)
        }
        home.view.isHidden = viewMode != .home && home.model.page == nil
        showOverlay()
    }

    /// The other views say themselves what to do about an empty library.
    private func showOverlay() {
        let isWanted = LibraryStatusLine.overlayMessage(isScanning: library.isScanning, isEmpty: library.entries.isEmpty) != nil
        overlayLabel.isHidden = !isWanted || viewMode != .grid
    }

    private var currentKeyView: NSView {
        switch viewMode {
        case .grid, .consoles: collectionView
        case .home: home.view
        }
    }

    @objc func changeViewMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? LibraryViewMode else { return }
        show(mode)
    }

    /// Hidden, it lies beyond the window's edge and the games take its room.
    private func placeSidebar() {
        sidebarLeading?.constant = showsFilters ? 0 : -Self.sidebarWidth
        sidebarViews.forEach { $0.isHidden = !showsFilters }
        placeCabinetButton()
        sidebar.isHidden = !showsFilters || viewMode.listsConsoles
        consoles.listView.isHidden = !showsFilters || !viewMode.listsConsoles
    }

    private func placeCabinetButton() {
        cabinetButton.isHidden = !showsFilters || !offersCabinetMode
    }

    @objc func toggleFilters(_ sender: Any?) {
        toggleFilters()
    }

    @objc func goBack(_ sender: Any?) {
        goBack()
    }

    override func reloadArtwork() {
        super.reloadArtwork()
        home.model.reloadArtwork()
    }

    override func dropPictures() {
        super.dropPictures()
        home.dropPictures()
    }

    override func restorePictures() {
        super.restorePictures()
        home.restorePictures()
    }

    // MARK: - Actions

    @objc private func cabinetTapped() {
        onCabinetToggle?()
    }

    @objc func launchSelectedGame(_ sender: Any?) {
        launchSelected()
    }

    @objc private func launchSelectedGameLinked(_ sender: Any?) {
        selectedGame?.linkedVariant.map(launch)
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
        select(nil)
    }

    @objc func toggleFavorite(_ sender: Any?) {
        toggleFavoriteSelected()
    }

    /// Library > Remove from Library: asks whether the files go too.
    @objc func removeFromLibrary(_ sender: Any?) {
        guard let game = selectedGame else { return }
        remove(game)
    }

    @objc func restoreRemovedGames(_ sender: Any?) {
        library.restoreRemovedGames()
    }

    /// Library > Show in Finder: the file the game boots, or the nearest
    /// folder above it when the file has moved since the last scan.
    @objc func showInFinder(_ sender: Any?) {
        guard let game = selectedGame else { return }
        fileRevealer.reveal(game.mediaURL)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(changeViewMode(_:)):
            menuItem.state = menuItem.representedObject as? LibraryViewMode == viewMode ? .on : .off
            return true
        case #selector(toggleFilters(_:)):
            menuItem.title = LibraryFiltersText.toggleTitle(showsFilters: showsFilters, in: viewMode)
            return true
        case #selector(goBack(_:)):
            return canGoBack
        case #selector(removeFromLibrary(_:)):
            return gameRemover != nil && selectedGame != nil
        case #selector(restoreRemovedGames(_:)):
            return library.hasRemovedGames
        case #selector(showInFinder(_:)):
            return selectedGame?.available == true
        default:
            return true
        }
    }

    // MARK: - Context menu

    /// Right-clicking a tile selects it, as in the Finder, and offers the
    /// Library menu's game actions; empty space offers none.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let game = selectClickedTile() else { return }
        var items: [NSMenuItem?] = [
            contextItem(String(localized: "Show Game Page"), #selector(showGamePage(_:))),
            contextItem(String(localized: "Launch Game"), #selector(launchSelectedGame(_:))),
            contextItem(game.isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"), #selector(toggleFavorite(_:))),
            nil,
            contextItem(String(localized: "Get Info"), #selector(showGameInfo(_:))),
            contextItem(String(localized: "Show in Finder"), #selector(showInFinder(_:))),
            nil,
            contextItem(String(localized: "Remove from Library…"), #selector(removeFromLibrary(_:))),
        ]
        if game.linkedVariant != nil {
            items.insert(contextItem(String(localized: "Launch with 2 Players"), #selector(launchSelectedGameLinked(_:))), at: 2)
        }
        for item in items {
            menu.addItem(item ?? .separator())
        }
    }

    private func selectClickedTile() -> GameDefinition? {
        guard let event = collectionView.window?.currentEvent,
              let indexPath = collectionView.indexPathForItem(at: collectionView.convert(event.locationInWindow, from: nil)),
              indexPath.item < visibleGames.count
        else { return nil }
        if collectionView.selectionIndexPaths != [indexPath] {
            collectionView.selectionIndexPaths = [indexPath]
            selectionDidChange()
        }
        return visibleGames[indexPath.item]
    }

    private func contextItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    // MARK: - Dropped files

    /// Installs dropped packages. Ones more than one emulator installs ask
    /// which; ones none does are reported.
    func installPackages(_ urls: [URL]) {
        let plan = ManualImportPlan(urls: urls) { [library] url in
            library.emulators(accepting: url).filter { $0.action == .install }
        }
        for batch in plan.batches {
            guard let emulatorID = batch.needsChoice ? chooseEmulator(for: batch) : batch.emulators.first?.id else {
                continue
            }
            install(batch.urls, emulatorID: emulatorID)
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

    /// Library > Search: puts the keyboard in the toolbar's search field.
    @objc func focusSearch(_ sender: Any?) {
        view.window?.makeKeyAndOrderFront(nil)
        onSearchRequest?()
    }
}

extension LibraryViewController: LibraryNavigating {
    var canGoBack: Bool { home.model.openGame != nil }
    var showsFilters: Bool { viewModeMemory.showsFilters }
    var isFiltering: Bool { !viewMode.listsConsoles && sidebar.filter(search: "") != .all }

    /// The filters go on applying while they are hidden.
    func toggleFilters() {
        viewModeMemory.showsFilters.toggle()
        if !showsFilters, let focused = view.window?.firstResponder as? NSView, focused.isDescendant(of: sidebar) || focused.isDescendant(of: consoles.listView) {
            view.window?.makeFirstResponder(currentKeyView)
        }
        placeSidebar()
        onNavigationChange?()
    }

    func goBack() {
        home.model.goBack()
    }

    /// The open page closes; its game is selected in the grid.
    func show(_ mode: LibraryViewMode) {
        guard mode != viewMode else { return }
        let game = selectedGame
        viewMode = mode
        viewModeMemory.mode = mode
        home.model.removePage()
        // The sidebars differ, and with them which games there are.
        placeSidebar()
        libraryDidChange()
        showCurrentView()
        select(game)
        if mode.showsTiles {
            collectionView.scrollToItems(at: collectionView.selectionIndexPaths, scrollPosition: .centeredVertically)
        }
        view.window?.makeFirstResponder(currentKeyView)
        selectionDidChange()
        onNavigationChange?()
    }
}

extension LibraryViewController: HomeActions {
    func play(_ game: GameDefinition) {
        launch(game)
    }

    func toggleFavorite(of game: GameDefinition) {
        favorites.toggle(game.id)
    }

    func remove(_ game: GameDefinition) {
        gameRemover?.remove(game)
    }

    func importGames(_ files: [URL]) -> Bool {
        guard let dropImporter, !files.isEmpty else { return false }
        dropImporter.importDropped(files)
        return true
    }

    func canReveal(_ game: GameDefinition) -> Bool {
        game.available
    }

    func reveal(_ game: GameDefinition) {
        fileRevealer.reveal(game.mediaURL)
    }
}

extension LibraryViewController: PictureScreen {
    var isOnScreen: Bool { isViewLoaded && view.window?.occlusionState.contains(.visible) == true }
}
