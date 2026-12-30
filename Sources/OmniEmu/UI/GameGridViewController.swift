import AppKit

/// Shared grid behaviour for the desktop and cabinet library screens:
/// collection data source/delegate, selection, launch/favorite actions, and
/// library observation. Layout and chrome stay in the concrete controllers.
@MainActor
class GameGridViewController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    let library: GameLibrary
    let favorites: FavoriteStore
    let artworkLoader: ArtworkImageLoader
    let collectionView = NSCollectionView()

    private(set) var visibleGames: [GameDefinition] = []
    /// Every tile there is, those waiting to be reused included.
    private let cells = NSHashTable<GameCellView>.weakObjects()
    private var showsArtwork = true
    /// Tile sizes for this screen, set when the grid is installed. The
    /// grid flexes the width to fill its rows (`GridTileFit`).
    private(set) var tileStyle = GameTileStyle.desktop
    /// Which details show under each title. Changing it resizes the
    /// tiles and redraws the grid, keeping the selection.
    var tileCaptions = GameTileCaptions() {
        didSet {
            guard tileCaptions != oldValue, isViewLoaded else { return }
            applyTileLayout()
            setVisibleGames(visibleGames, restoringSelectionOf: selectedGame)
        }
    }
    /// Size of the tiles relative to the screen's usual one.
    var tileScale: CGFloat = 1 {
        didSet {
            guard tileScale != oldValue, isViewLoaded else { return }
            applyTileLayout()
        }
    }
    private var libraryObserverToken: UUID?
    private var favoritesObserverToken: UUID?
    /// Queued and in-progress marks for the tiles; nil shows none.
    let scanProgress: LibraryScanProgress?
    private var scanProgressObserverToken: UUID?
    let accessibility: AccessibilityReading
    let notifications: NotificationCenter

    /// Notified when the selected game changes.
    var onSelectionChange: ((GameDefinition?) -> Void)?
    /// Called when the user asks to launch a game, with the light-gun mode
    /// that applies to this screen.
    var onLaunch: ((GameDefinition, Bool) -> Void)?

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        scanProgress: LibraryScanProgress? = nil,
        accessibility: AccessibilityReading,
        notifications: NotificationCenter
    ) {
        self.library = library
        self.favorites = favorites
        self.artworkLoader = artworkLoader
        self.scanProgress = scanProgress
        self.accessibility = accessibility
        self.notifications = notifications
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Whether launches from this screen pass light-gun configuration for
    /// every game. Light-gun games get it regardless (`GameLaunchService`).
    var launchLightGuns: Bool { false }

    /// Whether mouse clicks on the grid select (and double clicks launch)
    /// natively. A screen that routes clicks through its own input path
    /// turns this off so the two cannot both act on one press; keyboard
    /// selection is unaffected.
    var handlesMouseClicks: Bool { true }

    /// Configures the shared grid's layout, data source, delegate, and scroll
    /// view. Subclasses add the scroll view (and any surrounding chrome).
    func installCollectionView(
        in scrollView: NSScrollView,
        tileStyle: GameTileStyle,
        sectionInset: NSEdgeInsets,
        interitemSpacing: CGFloat,
        lineSpacing: CGFloat,
        background: NSColor
    ) {
        self.tileStyle = tileStyle
        let layout = NSCollectionViewFlowLayout()
        layout.sectionInset = sectionInset
        layout.minimumInteritemSpacing = interitemSpacing
        layout.minimumLineSpacing = lineSpacing
        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(GameCellView.self, forItemWithIdentifier: GameCellView.identifier)
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [background]
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        applyTileLayout()
        // The clip view's width is the room rows have, scroller excluded.
        scrollView.contentView.postsFrameChangedNotifications = true
        notifications.addObserver(
            self,
            selector: #selector(gridWidthChanged),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )
    }

    @objc private func gridWidthChanged() {
        applyTileLayout()
    }

    /// Resizes the grid's items for the current style, captions and width.
    private func applyTileLayout() {
        guard let layout = collectionView.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        let clipWidth = collectionView.enclosingScrollView?.contentView.bounds.width ?? 0
        let rowWidth = clipWidth - layout.sectionInset.left - layout.sectionInset.right
        let fit = GridTileFit(idealWidth: tileStyle.width * tileScale, spacing: layout.minimumInteritemSpacing)
        let size = tileStyle.resized(toWidth: fit.tileWidth(forWidth: rowWidth)).itemSize(captions: tileCaptions)
        guard size != layout.itemSize else { return }
        layout.itemSize = size
        layout.invalidateLayout()
    }

    /// Registers for library/favorites changes and performs the initial load.
    /// Both controllers stay resident, so they reload on every notification.
    func bindToLibrary() {
        libraryObserverToken = library.addObserver { [weak self] in
            self?.libraryDidChange()
        }
        favoritesObserverToken = favorites.addObserver { [weak self] in
            self?.favoritesDidChange()
        }
        scanProgressObserverToken = scanProgress?.addObserver { [weak self] change in
            self?.scanProgressChanged(change)
        }
        libraryDidChange()
        if let scanProgress {
            scanSummaryDidChange(scanProgress.summary)
        }
    }

    /// Override to refresh screen-specific chrome.
    func libraryDidChange() {}
    func favoritesDidChange() {}
    /// Override to show the overall scan progress.
    func scanSummaryDidChange(_ summary: LibraryScanSummary) {}

    /// Updates only the on-screen tiles whose state changed; tiles that
    /// scroll in later pick up their state when they are configured.
    private func scanProgressChanged(_ change: LibraryScanChange) {
        if let scanProgress, !change.changedGameIDs.isEmpty {
            for indexPath in collectionView.indexPathsForVisibleItems() where indexPath.item < visibleGames.count {
                let id = visibleGames[indexPath.item].id
                guard change.changedGameIDs.contains(id),
                      let cell = collectionView.item(at: indexPath) as? GameCellView else { continue }
                cell.setWorkState(scanProgress.state(for: id), animated: true, reducesMotion: accessibility.reducesMotion)
            }
        }
        scanSummaryDidChange(change.summary)
    }

    /// Removes the observers this class registered before release. Call
    /// from the owner on the main actor; `deinit` must not hop onto the main
    /// actor to do this. A subclass that registers its own observers
    /// overrides this, removes them, and calls super.
    func tearDown() {
        if let libraryObserverToken {
            library.removeObserver(libraryObserverToken)
            self.libraryObserverToken = nil
        }
        if let favoritesObserverToken {
            favorites.removeObserver(favoritesObserverToken)
            self.favoritesObserverToken = nil
        }
        if let scanProgressObserverToken {
            scanProgress?.removeObserver(scanProgressObserverToken)
            self.scanProgressObserverToken = nil
        }
    }

    /// Replaces the visible games, reloads the grid, and restores the previous
    /// selection by id when it still exists.
    func setVisibleGames(_ games: [GameDefinition], restoringSelectionOf previous: GameDefinition?) {
        visibleGames = games
        collectionView.reloadData()
        if let previous, let index = visibleGames.firstIndex(where: { $0.id == previous.id }) {
            // Assigning replaces the selection; `selectItems(at:)` from
            // code would add to whatever survived the reload.
            collectionView.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        }
    }

    var selectedGame: GameDefinition? {
        guard let first = collectionView.selectionIndexPaths.first, first.item < visibleGames.count else {
            return nil
        }
        return visibleGames[first.item]
    }

    /// Hook for subclasses that update status chrome on selection changes.
    func selectionDidChange() {
        onSelectionChange?(selectedGame)
    }

    func launchSelected() {
        guard let game = selectedGame else { return }
        NSLog("OmniEmu launchSelected: %@ (%@)", game.title, game.shortName)
        launch(game)
    }

    /// Override to do more than select the game.
    func gameClicked(_ game: GameDefinition, on cell: GameCellView) {}

    func gameDoubleClicked(_ game: GameDefinition) {
        launch(game)
    }

    /// The one launch path (menu/Return, cabinet select, double click):
    /// unavailable games explain themselves instead of launching.
    func launch(_ game: GameDefinition) {
        guard game.available else {
            presentVolumeUnavailable(game)
            return
        }
        onLaunch?(game, launchLightGuns)
    }

    /// Games on a disconnected volume stay listed but cannot launch; say
    /// why instead of silently ignoring the attempt.
    private func presentVolumeUnavailable(_ game: GameDefinition) {
        let volumeName = LibraryVolumeTracker.volumeRoot(game.mediaURL.path)
            .map { URL(fileURLWithPath: $0).lastPathComponent } ?? "external"
        let alert = NSAlert()
        alert.messageText = String(localized: "Game volume not connected")
        alert.informativeText = String(localized: "“\(game.displayTitle)” is on the volume “\(volumeName)”, which is not connected. Connect the volume, then rescan the library.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    func toggleFavoriteSelected() {
        guard let game = selectedGame else { return }
        favorites.toggle(game.id)
    }

    /// Returns the game whose grid cell contains a point in this view's
    /// coordinate space. Used to map gun cursor positions onto games.
    func gameAt(pointInView point: NSPoint) -> GameDefinition? {
        let p = collectionView.convert(point, from: view)
        guard let indexPath = collectionView.indexPathForItem(at: p),
              indexPath.item < visibleGames.count else { return nil }
        return visibleGames[indexPath.item]
    }

    /// Return/Enter; cabinet overrides this to activate a focused chip.
    func handleReturnKey() {
        launchSelected()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // Return, Enter
            handleReturnKey()
        case 3: // F
            toggleFavoriteSelected()
        default:
            super.keyDown(with: event)
        }
    }

    /// Shows the tiles' images from the loader's current folders.
    func reloadArtwork() {
        guard isViewLoaded else { return }
        collectionView.reloadItems(at: collectionView.indexPathsForVisibleItems())
    }

    // MARK: - Making room for a game

    func dropPictures() {
        showsArtwork = false
        cells.allObjects.forEach { $0.dropArtwork() }
    }

    func restorePictures() {
        showsArtwork = true
        cells.allObjects.forEach { $0.loadArtwork() }
    }

    // MARK: - Collection data source / delegate

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        visibleGames.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GameCellView.identifier, for: indexPath)
        guard let cell = item as? GameCellView else { return item }
        let game = visibleGames[indexPath.item]
        cells.add(cell)
        cell.configure(
            game: game,
            loader: artworkLoader,
            style: tileStyle,
            captions: tileCaptions,
            workState: scanProgress?.state(for: game.id),
            showsArtwork: showsArtwork,
            reducesMotion: accessibility.reducesMotion
        )
        cell.onClick = handlesMouseClicks ? { [weak self, weak cell] in
            guard let cell else { return }
            self?.gameClicked(game, on: cell)
        } : nil
        cell.onDoubleClick = handlesMouseClicks ? { [weak self] in
            self?.gameDoubleClicked(game)
        } : nil
        return cell
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        shouldSelectItemsAt indexPaths: Set<IndexPath>
    ) -> Set<IndexPath> {
        guard !handlesMouseClicks, let event = collectionView.window?.currentEvent else { return indexPaths }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged,
             .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            return []
        default:
            return indexPaths
        }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        selectionDidChange()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        selectionDidChange()
    }
}
