import Clocks
import AppKit
import XCTest
@testable import OmniEmu

/// The library's console view, modelled on OpenEmu's.
@MainActor
final class ConsoleViewTests: XCTestCase {
    private let pong = GameDefinition.fixture(shortName: "pong", title: "Pong")
    private let jak = GameDefinition.fixture(
        shortName: "jak", title: "Jak and Daxter", emulatorID: "pcsx2", consoleKey: "ps2", consoleTitle: "PlayStation 2"
    )
    private let memory = FixedConsoleMemory()
    private let setup = FakeConsoleSetup()
    private let fs = FakeFS()

    private func makeWindow(
        _ mode: LibraryViewMode = .consoles, games: [GameDefinition]? = nil
    ) throws -> (LibraryViewController, MainWindowController) {
        let paths = AppPaths.fixture
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let repository = JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs)
        repository.replaceAll(with: games ?? [pong, jak], scanRevision: GameLibrary.scanRevision)
        let history = PlayHistoryStore(paths: paths, fs: fs, clock: StubDateClock { Date(timeIntervalSince1970: 1000) })
        history.recordPlay(of: jak.id)
        let library = LibraryViewController(
            library: GameLibrary(
                providers: [], favorites: favorites, infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
                repository: repository, fs: fs
            ),
            favorites: favorites,
            artworkLoader: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            systemMappings: MAMEMappingConfig(), fileRevealer: NoFileRevealer(), isRemoteGame: { _ in false },
            home: .fixture(paths: paths, fs: fs),
            consoles: .fixture(memory: memory, history: history, setup: setup),
            viewModeMemory: FixedViewMode(mode),
            accessibility: FakeAccessibility(), links: RecordingLinks(), files: fs, notifications: NotificationCenter()
        )
        let main = MainWindowController(libraryVC: library)
        main.window?.isReleasedWhenClosed = false
        main.window?.layoutIfNeeded()
        return (library, main)
    }

    private func pick(_ collection: LibraryCollection, in library: LibraryViewController) throws {
        let row = try XCTUnwrap(library.consoles.listView.list?.row(of: collection))
        library.consoles.listView.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    func testFullScreenIsCabinetModeOnlyWhileThatIsOffered() throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        let window = try XCTUnwrap(main.window as? MainWindow)
        let button = try XCTUnwrap(library.view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Cabinet Mode" })
        var toggles = 0
        main.onCabinetToggle = { toggles += 1 }
        XCTAssertNil(window.onEnterFullScreen, "goes full screen itself")
        XCTAssertTrue(button.isHidden)

        main.offersCabinetMode = true
        library.offersCabinetMode = true
        window.toggleFullScreen(nil)
        XCTAssertEqual(toggles, 1)
        XCTAssertFalse(button.isHidden)
        library.toggleFilters(nil)
        XCTAssertTrue(button.isHidden, "goes with the sidebar")
        library.toggleFilters(nil)

        main.offersCabinetMode = false
        library.offersCabinetMode = false
        XCTAssertNil(window.onEnterFullScreen)
        XCTAssertTrue(button.isHidden)
    }

    func testListsEveryConsoleThePlayerRunsAndTheCollections() throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        let list = try XCTUnwrap(library.consoles.listView.list)
        XCTAssertEqual(list.item(.console("ps2"))?.count, 1)
        for system in LibretroSystem.all { XCTAssertNotNil(list.row(of: .console(system.console.key)), system.console.key) }
        let titles = list.rows.compactMap(\.item).filter { $0.collection.consoleKey != nil }.map(\.title)
        XCTAssertEqual(titles, titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(list.item(.allGames)?.count, 2)
        XCTAssertFalse(library.consoles.listView.isHidden)
        XCTAssertEqual(library.visibleGames.count, 2)
    }

    func testOnlyTheConsolesViewListsWhatIsNotShown() throws {
        for mode in LibraryViewMode.allCases {
            memory.collection = .allGames
            let (library, main) = try makeWindow(mode)
            defer { library.tearDown(); main.window?.close() }

            library.library.shownConsoles = [pong.consoleKey, "nes"]

            let everything = mode == .consoles
            XCTAssertEqual(library.visibleGames.map(\.id), everything ? [jak.id, pong.id] : [pong.id], "\(mode)")
            let list = try XCTUnwrap(library.consoles.listView.list)
            XCTAssertEqual(list.item(.console("ps2"))?.count, 1)
            XCTAssertEqual(list.item(.console("snes"))?.count, 0)
            XCTAssertEqual(list.item(.allGames)?.count, 2)
            let filters = try XCTUnwrap(library.library.filterFacets.first { $0.name == .console })
            XCTAssertFalse(filters.options.contains { $0.id == "ps2" })
            let shelves = try XCTUnwrap(library.children.compactMap { $0 as? HomeViewController }.first).model.shelves
            if mode == .home {
                XCTAssertEqual(Set(shelves.compactMap { $0.console?.key }), [pong.consoleKey, "nes"], "empty ones only when shown")
                XCTAssertFalse(shelves.flatMap(\.games).contains { $0.id == jak.id }, "not to continue either")
            }
            XCTAssertEqual(library.library.entries.count, 2, "the library still knows them")

            library.library.shownConsoles = nil
            XCTAssertEqual(library.visibleGames.count, 2)
        }
    }

    func testPickingAConsoleShowsItsGamesAndIsRemembered() throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        try pick(.console("ps2"), in: library)
        XCTAssertEqual(library.visibleGames.map(\.id), [jak.id])
        XCTAssertEqual(memory.collection, .console("ps2"))
        XCTAssertTrue(library.consoles.emptyView.isHidden)
        try pick(.recentlyPlayed, in: library)
        XCTAssertEqual(library.visibleGames.map(\.id), [jak.id])
        try pick(.favorites, in: library)
        XCTAssertEqual(library.visibleGames, [])
        XCTAssertTrue(library.consoles.emptyView.isHidden, "favorites are not for dragging games to")
    }

    func testAnEmptyConsoleOffersItsCoreAndTakesItsBIOS() async throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        try pick(.console("psx"), in: library)
        let empty = library.consoles.emptyView
        await empty.finishLoading()
        XCTAssertFalse(empty.isHidden)
        XCTAssertTrue(library.collectionView.enclosingScrollView?.isHidden == true)
        XCTAssertEqual(empty.playerGuide.guide?.steps.count, 3)

        let bios = URL(fileURLWithPath: "/mine/scph5501.bin", isDirectory: false)
        let well = try XCTUnwrap(empty.playerGuide.well)
        XCTAssertTrue(well.dropView.canAccept([bios]))
        XCTAssertTrue(well.dropView.onDrop([bios]))
        XCTAssertEqual(setup.added, [bios])

        try XCTUnwrap(empty.playerGuide.buttons.first).performClick(nil)
        XCTAssertEqual(setup.actions, [.downloadCore])
        await empty.finishLoading()
        XCTAssertEqual(empty.playerGuide.guide?.steps.first?.isDone, true)
    }

    func testHomeHasShelvesForEmptyConsolesToo() throws {
        let (library, main) = try makeWindow(.home)
        defer { library.tearDown(); main.window?.close() }
        let home = try XCTUnwrap(library.children.compactMap { $0 as? HomeViewController }.first)
        let shelves = home.model.shelves.filter { $0.console != nil }
        let empty = shelves.drop { !$0.games.isEmpty }
        XCTAssertTrue(shelves.contains { !$0.games.isEmpty })
        XCTAssertTrue(empty.contains { $0.console?.key == "psx" })
        XCTAssertTrue(empty.allSatisfy(\.games.isEmpty), "behind the consoles with games")
        XCTAssertEqual(Set(shelves.map(\.id)).count, shelves.count)
    }

    func testAConsoleWithoutBIOSHasNoPlaceForOne() async throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        try pick(.console("nes"), in: library)
        await library.consoles.emptyView.finishLoading()
        XCTAssertNil(library.consoles.emptyView.playerGuide.well)
        XCTAssertEqual(library.consoles.emptyView.playerGuide.guide?.steps.count, 2)
    }

    /// Made up, as every real one is to have a core.
    private static let consoleWithoutACore = ConsoleCatalog.Console(key: "coreless", title: "Coreless")

    func testAConsoleWithoutACoreLeadsToTheSettings() async throws {
        let empty = EmptyConsoleView(setup: setup, icons: NoConsoleIcons())
        empty.show(.console(Self.consoleWithoutACore))
        await empty.finishLoading()
        XCTAssertTrue(empty.playerGuide.isHidden)
        XCTAssertFalse(empty.settingsButton.isHidden)
        empty.settingsButton.performClick(nil)
        XCTAssertEqual(setup.settings, [Self.consoleWithoutACore.key])
    }

    func testGamesDroppedOnTheEmptyConsoleAreImported() throws {
        final class Importer: DropImporting {
            var urls: [URL] = []
            func importDropped(_ urls: [URL]) { self.urls += urls }
        }
        let (library, main) = try makeWindow(games: [])
        defer { library.tearDown(); main.window?.close() }
        XCTAssertFalse(library.consoles.emptyView.isHidden, "an empty library asks for games")
        let game = URL(fileURLWithPath: "/mine/game.nes", isDirectory: false)
        XCTAssertFalse(library.consoles.emptyView.gamesWell.onDrop([game]))
        let importer = Importer()
        library.dropImporter = importer
        XCTAssertTrue(library.consoles.emptyView.gamesWell.onDrop([game]))
        XCTAssertEqual(importer.urls, [game])
    }

    func testAClickSelectsAndADoubleClickLaunches() throws {
        let (library, main) = try makeWindow()
        defer { library.tearDown(); main.window?.close() }
        var launched: [String] = []
        library.onLaunch = { game, _ in launched.append(game.id) }
        library.collectionView.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(library.collectionView.item(at: 0) as? GameCellView)
        cell.onClick?()
        XCTAssertFalse(library.canGoBack, "no page opens")
        cell.onDoubleClick?()
        XCTAssertEqual(launched, [library.visibleGames[0].id])
    }

    func testTheToolbarSearchesInEveryView() throws {
        let (library, main) = try makeWindow(.grid)
        defer { library.tearDown(); main.window?.close() }
        let home = try XCTUnwrap(library.children.compactMap { $0 as? HomeViewController }.first)
        let toolbar = try XCTUnwrap(main.window?.toolbar)
        func field() throws -> NSSearchField {
            try XCTUnwrap(toolbar.items.compactMap { $0 as? NSSearchToolbarItem }.first).searchField
        }
        func type(_ text: String) throws {
            let field = try field()
            field.stringValue = text
            XCTAssertTrue(field.sendAction(field.action, to: field.target))
        }
        for mode in LibraryViewMode.allCases {
            library.show(mode)
            XCTAssertEqual(toolbar.items.last?.itemIdentifier, LibraryToolbar.search)
            XCTAssertEqual(library.consoles.listView.isHidden, !mode.listsConsoles)
            try type("jak")
            XCTAssertEqual(library.visibleGames.map(\.id), [jak.id])
            if mode == .home { XCTAssertEqual(Set(home.model.shelves.flatMap(\.games).map(\.id)), [jak.id]) }
            XCTAssertFalse(library.isFiltering, "the field tells of it already")
            try type("")
            XCTAssertEqual(library.visibleGames.count, 2)
        }

        try type("jak")
        library.show(.grid)
        XCTAssertEqual(try field().stringValue, "jak")
        XCTAssertEqual(library.visibleGames.map(\.id), [jak.id], "goes along to the other views")
    }

    func testTheSliderResizesTheGamesInEveryView() throws {
        let (library, main) = try makeWindow(.grid)
        defer { library.tearDown(); main.window?.close() }
        let home = try XCTUnwrap(library.children.compactMap { $0 as? HomeViewController }.first)
        let layout = try XCTUnwrap(library.collectionView.collectionViewLayout as? NSCollectionViewFlowLayout)
        XCTAssertEqual(library.sizeSlider.doubleValue, 1)
        func width(at scale: Double) -> CGFloat {
            library.sizeSlider.doubleValue = scale
            library.sizeSlider.sendAction(library.sizeSlider.action, to: library.sizeSlider.target)
            XCTAssertEqual(home.model.tileScale, scale)
            return layout.itemSize.width
        }
        for mode in LibraryViewMode.allCases {
            library.show(mode)
            XCTAssertFalse(library.sizeSlider.isHiddenOrHasHiddenAncestor)
            let widths = [0.5, 1, 1.8].map(width)
            XCTAssertEqual(widths, widths.sorted())
            XCTAssertEqual(Set(widths).count, 3)
        }
    }

    // MARK: - Setting the player up

    private func config(_ platforms: [String], emulators: [String]) -> AppConfig {
        var config = AppConfig(
            emulators: emulators.map { EmulatorConfig(id: $0, displayName: $0, executable: "/apps/\($0)") },
            disabledEmulatorIDs: [BackendID.libretro], cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: nil, sindenBorder: nil,
            paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        config.platforms = platforms.map { PlatformConfig(key: $0) }
        return config
    }

    func testUsingThePlayerSetsTheConsoleUp() throws {
        var current = config(["psx"], emulators: [BackendID.duckStation])
        let chooser = BuiltInPlayerChooserImpl(
            application: ConfigSurroundings.fixture.application, currentConfig: { current }, applyConfig: { current = $0 }
        )
        XCTAssertFalse(chooser.isRunnable("saturn"))
        XCTAssertTrue(chooser.isRunnable("psx"))
        XCTAssertFalse(chooser.usesBuiltInPlayer("psx"))
        chooser.useBuiltInPlayer(for: "saturn")
        XCTAssertTrue(chooser.usesBuiltInPlayer("saturn"))
        XCTAssertFalse(chooser.gameFolders(of: "saturn").isEmpty)
        XCTAssertEqual(current.disabledEmulatorIDs, [])
        XCTAssertEqual(Set(current.platforms.map(\.key)), ["psx", "saturn"])
    }

    private final class CoreSwitch: @unchecked Sendable {
        var value = false
    }

    private func stepsNow(of console: ConsoleCatalog.Console, from setup: ConsolePlayerSetup) async throws -> [PlatformPlayerGuide.Step] {
        let guide = await setup.guide(for: console)
        return try XCTUnwrap(guide).steps
    }

    func testTheStepsFollowTheCoreAndTheBIOS() async throws {
        var current = config([], emulators: [])
        let cores = FakeSetupCores()
        let firmware = LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/omniemu-tests/System", isDirectory: true), files: fs)
        let isInstalled = CoreSwitch()
        let setup = ConsolePlayerSetupImpl(
            cores: cores, isCoreInstalled: { _ in isInstalled.value }, bios: PlatformBIOSInstallerImpl(firmware: firmware),
            platforms: BuiltInPlayerChooserImpl(
                application: ConfigSurroundings.fixture.application, currentConfig: { current }, applyConfig: { current = $0 }
            ),
            chooseBIOS: { _ in [] }, openSettings: { _ in }
        )
        let psx = ConsoleCatalog.console(forKey: "psx")
        var steps = try await stepsNow(of: psx, from: setup)
        XCTAssertEqual(steps[0].buttons.map(\.action), [.downloadCore])
        XCTAssertNotNil(steps[1].well)

        setup.perform(.downloadCore, for: psx)
        XCTAssertTrue(cores.isInstalling(.beetlePSX))
        XCTAssertEqual(current.consoleEmulators, ["psx": BackendID.libretro], "nothing else ran it")
        isInstalled.value = true
        steps = try await stepsNow(of: psx, from: setup)
        XCTAssertTrue(steps[0].isDone)
        let none = await setup.guide(for: Self.consoleWithoutACore)
        XCTAssertNil(none)
    }

    func testCollectionsKeepTheirIDs() {
        for collection in [LibraryCollection.allGames, .recentlyPlayed, .favorites, .console("ps2")] {
            XCTAssertEqual(LibraryCollection(id: collection.id), collection)
        }
        XCTAssertNil(LibraryCollection(id: "gone"))
    }

    func testEveryConsoleWithACoreHasAPicture() {
        for system in LibretroSystem.all {
            XCTAssertNotNil(Bundle.main.url(forResource: "console_\(system.console.key)", withExtension: "png"), system.console.key)
        }
    }
}
