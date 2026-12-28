import AppKit

/// Full-screen game browser for cabinet mode. Deliberately separate layout
/// from the desktop `LibraryViewController`: no sidebar, no status bar — a
/// large grid plus two filter chip rows, all driven by d-pad, gun, and
/// keyboard. Row 0 holds shootable category buttons (favorites plus one per
/// facet); row 1 holds the selected category's option chips, with chevron
/// buttons paging the strip when it overflows. Grid behaviour and model
/// observation come from `GameGridViewController`.
@MainActor
final class CabinetLibraryViewController: GameGridViewController {
    /// Grid sizing shared by the installed layout and d-pad navigation.
    private static let gridMetrics = CabinetGridMetrics.cabinet

    private let gridScrollView = NSScrollView()

    // Filter strips: row 0 = category buttons, row 1 = the selected
    // category's option chips.
    private let stripsStack = NSStackView()
    private var strips: [FilterChipStripView] = []
    private let uptime: () -> TimeInterval

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        scanProgress: LibraryScanProgress?,
        accessibility: AccessibilityReading,
        notifications: NotificationCenter,
        uptime: @escaping () -> TimeInterval
    ) {
        self.uptime = uptime
        super.init(
            library: library, favorites: favorites, artworkLoader: artworkLoader, scanProgress: scanProgress,
            accessibility: accessibility, notifications: notifications
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private var filterModel = CabinetFilterViewModel(facets: [])

    // Filter focus (d-pad).
    private(set) var filterModeActive = false
    private var focusedRow = 0
    private var focusedChip = 0

    override var launchLightGuns: Bool { true }

    /// Clicks reach the grid as cursor triggers (the System Mouse or a
    /// gun), which the cabinet window controller turns into select-then-
    /// launch; native selection would pre-empt that decision.
    override var handlesMouseClicks: Bool { false }

    /// Fired when the cabinet user presses B on the keyboard; the cabinet
    /// window controller toggles the manual Sinden border override.
    var onToggleSindenBorder: (() -> Void)?

    /// Fired when the cabinet user presses P; the cabinet window controller
    /// swaps the bezel panel.
    var onSwitchPanel: (() -> Void)?
    var onInsertCoin: (() -> Void)?

    override func loadView() {
        // Constraint-based content. The cabinet window controller pins this
        // view to the bezel's tube area with proportional constraints, so
        // TAMIC must be off and no autoresizing-mask constraints may pin the
        // view to a stale frame.
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 1).cgColor
        view = root

        // Filter chip strips.
        stripsStack.translatesAutoresizingMaskIntoConstraints = false
        stripsStack.orientation = .vertical
        stripsStack.spacing = 2
        root.addSubview(stripsStack)

        // Grid.
        let metrics = Self.gridMetrics
        installCollectionView(
            in: gridScrollView,
            tileStyle: .cabinet,
            sectionInset: NSEdgeInsets(
                top: metrics.topInset,
                left: metrics.leftInset,
                bottom: metrics.bottomInset,
                right: metrics.rightInset
            ),
            interitemSpacing: metrics.interitemSpacing,
            lineSpacing: metrics.lineSpacing,
            background: NSColor(calibratedWhite: 0.05, alpha: 1)
        )
        root.addSubview(gridScrollView)

        NSLayoutConstraint.activate([
            stripsStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stripsStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stripsStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 6),

            gridScrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            gridScrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            gridScrollView.topAnchor.constraint(equalTo: stripsStack.bottomAnchor),
            gridScrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        bindToLibrary()
    }

    override func libraryDidChange() {
        reload()
    }

    override func favoritesDidChange() {
        reload()
    }

    // MARK: - Data

    private func reload() {
        let previous = selectedGame
        filterModel = CabinetFilterViewModel(
            facets: library.filterFacets,
            state: filterModel.state,
            selectedCategory: filterModel.selectedCategory
        )
        let onActivate: (CabinetFilterChip.Action) -> Void = { [weak self] action in
            self?.applyFilterChip(action)
        }
        rebuildStrips(onActivate: onActivate)

        var filter = filterModel.state
        filter.search = ""
        setVisibleGames(library.filtered(filter), restoringSelectionOf: previous)

        focusedRow = min(focusedRow, max(0, filterModel.rows.count - 1))
        focusedChip = min(focusedChip, max(0, filterModel.rows[focusedRow].count - 1))
        refreshFocusVisuals()
        onSelectionChange?(selectedGame)
    }

    private func rebuildStrips(onActivate: @escaping (CabinetFilterChip.Action) -> Void) {
        for view in stripsStack.arrangedSubviews {
            stripsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        strips = filterModel.rows.map { chips in
            let strip = FilterChipStripView(uptime: uptime)
            strip.translatesAutoresizingMaskIntoConstraints = false
            strip.configure(chips: chips, onActivate: onActivate)
            // Add to the stack first: constraints that reference the stack
            // need a common ancestor with it.
            stripsStack.addArrangedSubview(strip)
            NSLayoutConstraint.activate([
                strip.heightAnchor.constraint(equalToConstant: 44),
                strip.leadingAnchor.constraint(equalTo: stripsStack.leadingAnchor),
                strip.trailingAnchor.constraint(equalTo: stripsStack.trailingAnchor),
            ])
            return strip
        }
    }

    // MARK: - Filter chips

    private func applyFilterChip(_ action: CabinetFilterChip.Action) {
        let selectsCategory: Bool
        switch action {
        case .selectCategory: selectsCategory = true
        case .toggleFavorites, .toggle: selectsCategory = false
        }
        filterModel.apply(action)
        reload()
        if selectsCategory {
            // Focus drops into the freshly shown chip row.
            focusedRow = 1
            focusedChip = 0
            refreshFocusVisuals()
            scrollFocusedChipIntoView()
        }
    }

    private var focusedStrip: FilterChipStripView? {
        guard strips.indices.contains(focusedRow) else { return nil }
        return strips[focusedRow]
    }

    private func refreshFocusVisuals() {
        for (row, strip) in strips.enumerated() {
            strip.setFocusedIndex(filterModeActive && row == focusedRow ? focusedChip : nil)
        }
    }

    // MARK: - Filter focus (d-pad)

    /// Moves the d-pad focus from the grid into the filter chips.
    func enterFilterMode() {
        guard !filterModeActive else { return }
        filterModeActive = true
        refreshFocusVisuals()
        scrollFocusedChipIntoView()
    }

    func exitFilterMode() {
        filterModeActive = false
        refreshFocusVisuals()
        focusGrid()
    }

    /// D-pad while filter mode is active. Horizontal moves across a row,
    /// vertical switches between the category row and the option chip row;
    /// moving down past the chip row drops back into the grid.
    func moveFilterFocus(dx: Int, dy: Int) {
        guard filterModeActive, !filterModel.rows.isEmpty else { return }
        if dx != 0 {
            let count = filterModel.rows[focusedRow].count
            guard count > 0 else { return }
            focusedChip = min(max(focusedChip + dx, 0), count - 1)
        }
        if dy > 0 {
            // Up: toward the category row (row 0); nothing above it.
            if focusedRow > 0 {
                focusedRow -= 1
            }
        } else if dy < 0 {
            // Down: the option chip row, then back into the grid.
            if focusedRow < filterModel.rows.count - 1 {
                focusedRow += 1
            } else {
                exitFilterMode()
                return
            }
        }
        focusedChip = min(focusedChip, max(0, filterModel.rows[focusedRow].count - 1))
        refreshFocusVisuals()
        scrollFocusedChipIntoView()
    }

    /// A on the d-pad: toggle/select the focused chip.
    func activateFilter() {
        guard filterModeActive else { return }
        focusedStrip?.activateChip(at: focusedChip)
    }

    private func scrollFocusedChipIntoView() {
        focusedStrip?.scrollToChip(at: focusedChip)
    }

    // MARK: - Grid

    private var selectedIndex: Int? {
        guard let first = collectionView.selectionIndexPaths.first else { return nil }
        return first.item < visibleGames.count ? first.item : nil
    }

    /// Makes the grid the key view so arrow keys navigate selection.
    func focusGrid() {
        view.window?.makeFirstResponder(collectionView)
    }

    /// Pages the game grid one viewport toward `direction` (-1 up, +1 down).
    /// Driven by the bezel's painted scroll arrows.
    func scrollGrid(direction: Int) {
        let clipView = gridScrollView.contentView
        let clipHeight = clipView.bounds.height
        let documentHeight = gridScrollView.documentView?.frame.height ?? 0
        let maxY = max(0, documentHeight - clipHeight)
        guard maxY > 0 else { return }
        let origin = clipView.bounds.origin
        let step = clipHeight * 0.8 * CGFloat(direction)
        let y = min(max(origin.y + step, 0), maxY)
        clipView.scroll(to: NSPoint(x: origin.x, y: y))
        gridScrollView.reflectScrolledClipView(clipView)
    }

    /// Moves the selection one grid step and keeps it scrolled into view.
    /// A held d-pad direction is expected to call this repeatedly.
    func moveSelection(dx: Int, dy: Int) {
        guard let next = GridNavigation.nextIndex(
            from: selectedIndex,
            dx: dx,
            dy: dy,
            columns: displayedColumnCount,
            count: visibleGames.count
        ) else { return }
        selectItem(at: next)
    }

    /// Items per row as the grid is actually laid out: the items sharing
    /// the first item's row. Falls back to the metrics' arithmetic before
    /// the first layout pass.
    private var displayedColumnCount: Int {
        let fallback = Self.gridMetrics.columnCount(forWidth: collectionView.bounds.width)
        guard let firstRow = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame.minY else {
            return fallback
        }
        var columns = 0
        while columns < visibleGames.count,
              let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: columns, section: 0))?.frame,
              abs(frame.minY - firstRow) < 1 {
            columns += 1
        }
        return columns > 0 ? columns : fallback
    }

    /// Selects `game` and scrolls it into view; a no-op when it is not
    /// visible.
    func select(_ game: GameDefinition) {
        guard let index = visibleGames.firstIndex(where: { $0.id == game.id }) else { return }
        selectItem(at: index)
    }

    private func selectItem(at index: Int) {
        let path = IndexPath(item: index, section: 0)
        // Replace the selection: `selectItems(at:)` called from code adds
        // to it, whatever `allowsMultipleSelection` says.
        collectionView.selectionIndexPaths = [path]
        collectionView.scrollToItems(at: [path], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
        onSelectionChange?(selectedGame)
    }

    // MARK: - Actions

    override func handleReturnKey() {
        if filterModeActive {
            activateFilter()
        } else {
            super.handleReturnKey()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 11: // B — toggle the manual Sinden border override
            onToggleSindenBorder?()
        case 35: // P — swap the cabinet panel
            onSwitchPanel?()
        case 23 where !event.isARepeat: // 5 — insert a coin (MAME's coin 1 key)
            onInsertCoin?()
        default:
            super.keyDown(with: event)
        }
    }

    /// Restricts the grid to the given docked controller's games or clears
    /// the restriction. Driven by the control selector panel.
    func setControlChoice(_ choice: ControlChoice?) {
        let alreadySet = choice.map { $0.filter.isApplied(in: filterModel.state) }
            ?? ControlFilterState.isClear(filterModel.state)
        guard !alreadySet else { return }
        filterModel.setControlChoice(choice)
        reload()
    }

    /// Returns the gun hit target in this view's coordinate space; the
    /// cabinet input router maps it to a navigation action.
    func gunHitTarget(atPointInView point: NSPoint) -> CabinetInputRouter.GunHit {
        if let dx = strips.compactMap({ $0.arrowDirection(atPointInView: point, from: view) }).first {
            return .filterScroll(dx: dx)
        }
        if strips.contains(where: { $0.containsChip(atPointInView: point, from: view) }) {
            return .filterChip
        }
        if let game = gameAt(pointInView: point) {
            return .game(game)
        }
        return .miss
    }

    /// Gun trigger on a filter chip: activates it. Returns true when the
    /// point hit the chip strip, so the caller does not also treat it as a
    /// game shot.
    func activateFilterChipAt(pointInView point: NSPoint) -> Bool {
        for strip in strips {
            if strip.activateChip(atPointInView: point, from: view) {
                return true
            }
        }
        return false
    }

    /// Gun trigger on a strip chevron: pages that strip toward `dx`
    /// (-1 left, +1 right). Returns true when the point hit a chevron.
    func scrollFilterStrip(dx: Int, atPointInView point: NSPoint) -> Bool {
        for strip in strips where strip.arrowDirection(atPointInView: point, from: view) == dx {
            strip.pageScroll(direction: dx)
            return true
        }
        return false
    }
}
