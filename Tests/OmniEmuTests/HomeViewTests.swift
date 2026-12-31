import Clocks
import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class HomeViewTests: XCTestCase {
    private let pong = GameDefinition.fixture(shortName: "pong", title: "Pong", consoleKey: "arcade", consoleTitle: "Arcade")
    private let jak = GameDefinition.fixture(
        shortName: "jak", title: "Jak X", year: "2005", emulatorID: "pcsx2", serial: "SCES-53286", consoleKey: "ps2", consoleTitle: "PlayStation 2"
    )
    private let croc = GameDefinition.fixture(shortName: "croc", emulatorID: "duckstation", consoleKey: "psx", consoleTitle: "PlayStation")

    private func png(_ width: Int, _ height: Int) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    // MARK: - Shelves

    func testShelvesAreTheLastPlayedGamesThenTheConsolesOldestFirst() {
        let played = [jak.id: Date(timeIntervalSince1970: 1), croc.id: Date(timeIntervalSince1970: 2), "mame:gone": Date()]
        let shelves = HomeShelf.shelves(for: [jak, croc, pong], lastPlayed: played)
        XCTAssertEqual(shelves.first?.games, [croc, jak])
        XCTAssertEqual(shelves.first?.style, .recent)
        let consoles = shelves.dropFirst().map(\.title)
        XCTAssertEqual(Set(consoles), ["Arcade", "PlayStation", "PlayStation 2"])
        XCTAssertLessThan(consoles.firstIndex(of: "PlayStation")!, consoles.firstIndex(of: "PlayStation 2")!)
    }

    func testNothingPlayedMeansNoRecentShelf() {
        XCTAssertEqual(HomeShelf.shelves(for: [pong], lastPlayed: [:]).map(\.title), ["Arcade"])
    }

    // MARK: - Layout

    func testTheCoverStaysInItsColumnAndEnlargesInTheMiddle() {
        let layout = GamePageLayout(size: CGSize(width: 1000, height: 800))
        for aspect in [0.7, 1, 1.4] {
            let cover = layout.coverRect(aspect: aspect)
            XCTAssertLessThan(cover.maxX, layout.detailsLeading)
            XCTAssertLessThanOrEqual(cover.maxY, 800 - GamePageLayout.margin + 0.5)
            XCTAssertEqual(cover.width / cover.height, aspect, accuracy: 0.001)
            let zoomed = layout.zoomedCoverRect(aspect: aspect)
            XCTAssertEqual(zoomed.midX, 500, accuracy: 0.001)
            XCTAssertEqual(zoomed.midY, 400, accuracy: 0.001)
            XCTAssertGreaterThan(zoomed.width, cover.width)
        }
        XCTAssertEqual(GamePageLayout.aspect(of: CGSize(width: 900, height: 100)), 1.8)
        XCTAssertEqual(GamePageLayout.aspect(of: nil), PosterGeometry.placeholderAspect)
    }

    // MARK: - Pages

    func testBackGoesFromTheEnlargedCoverToThePageToTheShelves() {
        let model = HomeModel.fixture()
        var changes = 0
        model.onPageChange = { changes += 1 }
        model.show([pong, jak])
        XCTAssertFalse(model.goBack())

        model.open(jak, tileID: "a", source: .zero, cover: nil)
        XCTAssertEqual(model.openGame, jak)
        model.pageAppeared()
        model.toggleZoom()
        XCTAssertEqual(model.page?.stage, .zoomed)
        XCTAssertTrue(model.goBack())
        XCTAssertEqual(model.page?.stage, .shown)
        XCTAssertTrue(model.goBack())
        XCTAssertNil(model.page)
        XCTAssertEqual(changes, 2, "once opened, once closed")
    }

    func testScreenshotsEnlargeAndStepWithTheArrowKeys() throws {
        let home = HomeViewController.fixture()
        defer { home.tearDown() }
        let model = home.model
        model.show([jak])
        model.open(jak, tileID: "a", source: .zero, cover: nil)
        model.pageAppeared()
        let page = try XCTUnwrap(model.page?.id)
        XCTAssertFalse(model.add(NSImage(), to: UUID()), "found for a page that closed")
        XCTAssertTrue(model.add(NSImage(), to: page))
        XCTAssertTrue(model.add(NSImage(), to: page))

        func press(_ keyCode: UInt16) throws {
            home.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode
            )))
        }
        model.openScreen(5)
        XCTAssertNil(model.page?.openScreen)
        model.openScreen(0)
        try press(123)
        XCTAssertEqual(model.page?.openScreen, 0, "none before the first")
        try press(124)
        try press(124)
        XCTAssertEqual(model.page?.openScreen, 1, "none after the last")
        try press(53)
        XCTAssertNil(model.page?.openScreen)
        XCTAssertEqual(model.openGame, jak, "Escape closed only the screenshot")
    }

    func testThePageClosesWhenItsGameIsFilteredOut() {
        let model = HomeModel.fixture()
        model.show([pong, jak])
        model.open(jak, tileID: "a", source: .zero, cover: nil)
        model.show([jak])
        XCTAssertNotNil(model.page)
        model.show([pong])
        XCTAssertNil(model.page)
    }

    func testFactsLeaveOutWhatIsUnknown() {
        XCTAssertEqual(GamePageFacts.columns(for: jak), [["2005"], ["PlayStation 2", "PCSX2", "SCES-53286"]])
    }

    // MARK: - Pictures

    func testABackdropIsFoundOnceAndKeptOnDisk() async throws {
        let fs = FakeFS()
        let finder = try FakePictureFinder([
            ArtworkOption(sourceName: "x", kind: .title, data: png(10, 10)),
            ArtworkOption(sourceName: "x", kind: .snap, data: png(20, 10)),
        ])
        let first = GamePictureLibrary(finder: finder, paths: .fixture, fs: fs)
        let image = await first.backdrop(for: jak)
        XCTAssertEqual(image?.size.width, 20, "a screenshot beats the title screen")

        let later = GamePictureLibrary(finder: finder, paths: .fixture, fs: fs)
        let kept = await later.backdrop(for: jak)
        XCTAssertEqual(kept?.size.width, 20)
        XCTAssertEqual(finder.requests, 1)
    }

    func testAGameWithoutPicturesIsAskedAboutOnce() async {
        let finder = FakePictureFinder()
        let pictures = GamePictureLibrary(finder: finder, paths: .fixture, fs: FakeFS())
        for _ in 0 ..< 2 {
            let image = await pictures.backdrop(for: jak)
            XCTAssertNil(image)
        }
        XCTAssertEqual(finder.requests, 1)
    }

    // MARK: - History

    func testHistoryOutlivesTheStoreAndFollowsAGameToAnotherEmulator() {
        let fs = FakeFS()
        let date = Date(timeIntervalSince1970: 1000)
        let store = PlayHistoryStore(paths: .fixture, fs: fs, clock: StubDateClock { date })
        var notified = 0
        store.addObserver { notified += 1 }
        store.recordPlay(of: "pcsx2:jak")
        XCTAssertEqual(PlayHistoryStore(paths: .fixture, fs: fs, clock: StubDateClock { date }).lastPlayed, ["pcsx2:jak": date])
        store.carry([GameDataMove(
            from: GameIdentity(emulatorID: "pcsx2", shortName: "jak"), to: GameIdentity(emulatorID: "libretro", shortName: "jak")
        )])
        XCTAssertEqual(store.lastPlayed, ["libretro:jak": date])
        XCTAssertEqual(notified, 2)
    }

    // MARK: - The library window

    private func makeLibrary(_ memory: LibraryViewModeMemory) -> LibraryViewController {
        let fs = FakeFS()
        let paths = AppPaths.fixture
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let repository = JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs)
        repository.replaceAll(with: [pong, jak], scanRevision: GameLibrary.scanRevision)
        return LibraryViewController(
            library: GameLibrary(
                providers: [], favorites: favorites, infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
                repository: repository, fs: fs
            ),
            favorites: favorites,
            artworkLoader: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            systemMappings: MAMEMappingConfig(), fileRevealer: NoFileRevealer(), isRemoteGame: { _ in false },
            home: .fixture(paths: paths, fs: fs), consoles: .fixture(paths: paths, fs: fs), viewModeMemory: memory,
            accessibility: FakeAccessibility(), links: RecordingLinks(), files: fs, notifications: NotificationCenter()
        )
    }

    private func home(in library: LibraryViewController) throws -> HomeViewController {
        try XCTUnwrap(library.children.compactMap { $0 as? HomeViewController }.first)
    }

    func testTheToolbarSwitchesViewsAndGoesBack() throws {
        let memory = FixedViewMode(.grid)
        let library = makeLibrary(memory)
        defer { library.tearDown() }
        let main = MainWindowController(libraryVC: library)
        defer { main.window?.close() }
        let items = try XCTUnwrap(main.window?.toolbar?.items)
        let views = try XCTUnwrap(items.compactMap { $0 as? NSToolbarItemGroup }.first)
        let back = try XCTUnwrap(items.first { $0.itemIdentifier == LibraryToolbar.back })
        let home = try home(in: library)
        XCTAssertEqual(views.selectedIndex, 0)
        XCTAssertTrue(home.view.isHidden)
        XCTAssertTrue(home.model.shelves.isEmpty, "loads nothing while hidden")

        views.selectedIndex = 1
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(views.action), to: views.target, from: views))
        XCTAssertEqual(memory.mode, .home)
        XCTAssertFalse(home.view.isHidden)
        XCTAssertEqual(home.model.shelves.flatMap(\.games).count, 2)
        XCTAssertNil(library.selectedGame)
        XCTAssertFalse(library.canGoBack)

        home.model.open(jak, tileID: "a", source: .zero, cover: nil)
        XCTAssertEqual(library.selectedGame?.id, jak.id, "the menus act on the open game")
        XCTAssertTrue(library.canGoBack)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(back.action), to: back.target, from: back))
        XCTAssertFalse(library.canGoBack)
    }

    func testTheOpenGameIsSelectedInTheGrid() throws {
        let library = makeLibrary(FixedViewMode(.home))
        defer { library.tearDown() }
        library.loadViewIfNeeded()
        let home = try home(in: library)
        home.model.open(jak, tileID: "a", source: .zero, cover: nil)
        library.show(.grid)
        XCTAssertEqual(library.selectedGame?.id, jak.id)
        XCTAssertNil(home.model.page)
    }

    /// The library in a window, showing the grid, with the tile of its first game.
    private func grid() throws -> (LibraryViewController, NSWindow, GameCellView, GameDefinition) {
        let library = makeLibrary(FixedViewMode(.grid))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = library.view
        window.layoutIfNeeded()
        library.collectionView.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(library.collectionView.item(at: 0) as? GameCellView)
        cell.view.layoutSubtreeIfNeeded()
        return (library, window, cell, library.visibleGames[0])
    }

    func testAClickInTheGridOpensThePageOverIt() throws {
        let (library, window, cell, game) = try grid()
        defer { library.tearDown(); window.close() }
        let home = try home(in: library)
        var launched: [String] = []
        library.onLaunch = { game, _ in launched.append(game.id) }

        cell.onClick?()
        cell.onDoubleClick?()
        XCTAssertEqual(launched, [], "the page has the Play button")
        XCTAssertEqual(library.selectedGame?.id, game.id)
        XCTAssertTrue(library.canGoBack)
        XCTAssertFalse(home.view.isHidden)
        XCTAssertTrue(home.model.shelves.isEmpty)
        XCTAssertTrue(window.firstResponder === home.view)
        let source = try XCTUnwrap(home.model.page?.source)
        XCTAssertTrue(home.view.bounds.contains(source))
        XCTAssertLessThan(source.minY, 100, "measured from the top, where the first row is")

        library.goBack()
        XCTAssertTrue(home.view.isHidden)
        XCTAssertTrue(window.firstResponder === library.collectionView)
    }

    func testLaunchingDirectlyTakesADoubleClickAndNoPage() throws {
        let (library, window, cell, game) = try grid()
        defer { library.tearDown(); window.close() }
        var launched: [String] = []
        library.onLaunch = { game, _ in launched.append(game.id) }
        // Applies to tiles already on screen.
        library.launchesGamesDirectly = true

        cell.onClick?()
        XCTAssertNil(try home(in: library).model.page)
        XCTAssertEqual(launched, [])
        cell.onDoubleClick?()
        XCTAssertEqual(launched, [game.id])
    }

    func testThePageTakesClicksOnlyOnceItsCoverLanded() {
        let model = HomeModel.fixture()
        model.show([jak])
        model.open(jak, tileID: "a", source: .zero, cover: nil)
        XCTAssertEqual(model.page?.hasLanded, false)
        model.pageAppeared()
        XCTAssertEqual(model.page?.hasLanded, true)
    }

    func testHomeIsTheViewUntilAnotherIsChosen() throws {
        let suite = "HomeViewTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LibraryViewModeMemoryImpl(defaults: defaults).mode, .home)
        LibraryViewModeMemoryImpl(defaults: defaults).mode = .grid
        XCTAssertEqual(LibraryViewModeMemoryImpl(defaults: defaults).mode, .grid)

        XCTAssertEqual(LibraryViewModeMemoryImpl(defaults: defaults).tileScale, 1)
        LibraryViewModeMemoryImpl(defaults: defaults).tileScale = 9
        XCTAssertEqual(LibraryViewModeMemoryImpl(defaults: defaults).tileScale, GameTileScale.range.upperBound)
    }

    // MARK: - Filters

    private func buttons(in view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    func testAHiddenFilterIsGoneAndNoLongerApplies() throws {
        let (library, window, _, _) = try grid()
        defer { library.tearDown(); window.close() }
        let console = try XCTUnwrap(buttons(in: library.view).first { $0.title == "PlayStation 2" })
        console.performClick(nil)
        XCTAssertEqual(library.visibleGames.map(\.id), [jak.id])
        XCTAssertTrue(library.isFiltering)

        library.hiddenFilters = [.console, .favorites]
        XCTAssertEqual(library.visibleGames.count, 2)
        XCTAssertFalse(library.isFiltering)
        let shown = buttons(in: library.view).filter { !$0.isHidden }.map(\.title)
        XCTAssertFalse(shown.contains("PlayStation 2"))
        XCTAssertFalse(shown.contains("★ Favorites"))

        library.hiddenFilters = []
        let back = try XCTUnwrap(buttons(in: library.view).first { $0.title == "PlayStation 2" })
        XCTAssertEqual(back.state, .off)
    }

    func testTheToolbarHidesTheFiltersAndSearchLeavesThemHidden() throws {
        let memory = FixedViewMode(.grid)
        let library = makeLibrary(memory)
        defer { library.tearDown() }
        let main = MainWindowController(libraryVC: library)
        defer { main.window?.close() }
        let window = try XCTUnwrap(main.window)
        window.layoutIfNeeded()
        let item = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier == LibraryToolbar.filters })
        let grid = try XCTUnwrap(library.collectionView.enclosingScrollView)
        XCTAssertEqual(grid.frame.minX, 250)
        XCTAssertEqual(item.toolTip, "Hide Filters")

        try XCTUnwrap(buttons(in: library.view).first { $0.title == "PlayStation 2" }).performClick(nil)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        window.layoutIfNeeded()
        XCTAssertFalse(memory.showsFilters)
        XCTAssertEqual(grid.frame.minX, 0)
        XCTAssertEqual(grid.frame.maxX, library.view.bounds.maxX)
        XCTAssertEqual(item.toolTip, "Show Filters")
        XCTAssertEqual(library.visibleGames.map(\.id), [jak.id], "still filtered")
        XCTAssertTrue(library.isFiltering)

        library.focusSearch(nil)
        window.layoutIfNeeded()
        XCTAssertFalse(memory.showsFilters)
        XCTAssertEqual(grid.frame.minX, 0)
        XCTAssertTrue(window.firstResponder is NSTextView, "the search field is being edited")
    }
}
