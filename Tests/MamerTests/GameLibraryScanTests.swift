import XCTest
@testable import mamer

@MainActor
final class GameLibraryScanTests: XCTestCase {
    private final class NoopLauncher: GameLauncher {
        var isRunning = false
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool { false }
        func terminate() {}
    }

    /// Completes immediately with `games`, or never when `hangs`.
    private final class FakeProvider: EmulatorProvider {
        let id: String
        let displayName: String
        let launcher: GameLauncher = NoopLauncher()
        var games: [GameDefinition]
        var hangs: Bool
        init(id: String, games: [GameDefinition] = [], hangs: Bool = false) {
            self.id = id
            self.displayName = id
            self.games = games
            self.hangs = hangs
        }
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
            guard !hangs else { return }
            completion(games)
        }
    }

    private func game(_ name: String, emulator: String) -> GameDefinition {
        .fixture(shortName: name, emulatorID: emulator, mediaPath: "/roms/\(emulator)/\(name).zip")
    }

    private func makeLibrary(
        providers: [FakeProvider],
        cached: [GameDefinition] = [],
        cachedRevision: Int = GameLibrary.scanRevision,
        repository: LibraryRepository? = nil,
        consoleEmulators: ConsoleEmulatorSelection = .automatic,
        timeout: TimeInterval = GameLibrary.defaultScanTimeout
    ) -> GameLibrary {
        let fs = FakeFS()
        let dir = URL(fileURLWithPath: "/mamer-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: dir.appendingPathComponent("Support"), cacheDirectory: dir.appendingPathComponent("Caches"))
        let repository = repository ?? (try! SQLiteLibraryRepository())
        if !cached.isEmpty {
            repository.replaceAll(with: cached, scanRevision: cachedRevision)
        }
        return GameLibrary(
            providers: providers,
            favorites: FavoriteStore(paths: paths, fs: fs),
            infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
            repository: repository,
            fs: fs,
            consoleEmulators: consoleEmulators,
            scanTimeout: timeout
        )
    }

    func testScanAggregatesProvidersInOrderAndSortsByTitle() {
        let library = makeLibrary(providers: [
            FakeProvider(id: "a", games: [game("zeta", emulator: "a")]),
            FakeProvider(id: "b", games: [game("alpha", emulator: "b")]),
        ])
        library.scan()
        XCTAssertFalse(library.isScanning)
        XCTAssertEqual(library.entries.map(\.title), ["alpha", "zeta"])
    }

    func testPickedEmulatorAloneListsItsConsole() {
        let emulators = [BackendID.duckStation, BackendID.libretro].map {
            EmulatorConfig(id: $0, displayName: $0, executable: "/x")
        }
        func game(_ id: String) -> GameDefinition {
            .fixture(shortName: id, emulatorID: id, mediaPath: "/roms/\(id).chd", consoleKey: "psx")
        }
        let old = game(BackendID.duckStation)
        let library = makeLibrary(
            providers: [
                FakeProvider(id: BackendID.duckStation, games: [old]),
                FakeProvider(id: BackendID.libretro, games: [game(BackendID.libretro)]),
            ],
            cached: [old],
            consoleEmulators: ConsoleEmulatorSelection(picks: ["psx": BackendID.libretro], emulators: emulators)
        )
        XCTAssertTrue(library.needsLaunchScan, "stored under another choice of emulators")
        library.scan()
        XCTAssertEqual(library.entries.map(\.emulatorID), [BackendID.libretro])
        XCTAssertFalse(library.needsLaunchScan)
    }

    func testStoredLibraryPaintsAtInitWithoutAScan() {
        let stored = game("stored", emulator: "a")
        let library = makeLibrary(providers: [FakeProvider(id: "a", hangs: true)], cached: [stored])
        XCTAssertTrue(library.hasStoredLibrary)
        XCTAssertFalse(library.isScanning)
        XCTAssertEqual(library.entries.map(\.shortName), ["stored"])
    }

    func testHasStoredLibraryOnlyOnceAScanIsStored() {
        let library = makeLibrary(providers: [FakeProvider(id: "a")])
        XCTAssertFalse(library.hasStoredLibrary, "first launch must scan")
        library.scan()
        XCTAssertTrue(library.hasStoredLibrary, "an empty scan still counts as stored")
    }

    func testCurrentStoredLibraryNeedsNoLaunchScan() {
        let library = makeLibrary(providers: [FakeProvider(id: "a")], cached: [game("stored", emulator: "a")])
        XCTAssertFalse(library.needsLaunchScan)
    }

    func testLibraryStoredUnderOlderScanRulesRescansAtLaunch() {
        let library = makeLibrary(
            providers: [FakeProvider(id: "a")],
            cached: [game("namco51", emulator: "a")],
            cachedRevision: GameLibrary.scanRevision - 1
        )
        XCTAssertEqual(library.entries.map(\.shortName), ["namco51"], "the stale list still paints first")
        XCTAssertTrue(library.needsLaunchScan)
        library.scan()
        XCTAssertFalse(library.needsLaunchScan)
        XCTAssertEqual(library.entries, [], "the rescan replaces what the old rules listed")
    }

    func testPartialRescanKeepsAStaleLibraryStale() {
        let repository = try! SQLiteLibraryRepository()
        let library = makeLibrary(
            providers: [FakeProvider(id: "a"), FakeProvider(id: "b")],
            cached: [game("old", emulator: "b")],
            cachedRevision: GameLibrary.scanRevision - 1,
            repository: repository
        )
        library.scan(emulatorIDs: ["a"])
        XCTAssertTrue(library.needsLaunchScan, "provider b's entries were kept, not rescanned")
        XCTAssertEqual(repository.storedScanRevision(), GameLibrary.scanRevision - 1)
    }

    func testLegacyStoreWithoutRevisionRescansAtLaunch() {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: URL(fileURLWithPath: "/mamer-tests/library.json"), fs: fs)
        let library = makeLibrary(providers: [FakeProvider(id: "a")], cached: [game("old", emulator: "a")], repository: legacy)
        XCTAssertTrue(library.needsLaunchScan)
    }

    func testDuplicateIDsAcrossProvidersListOnce() {
        let shared = game("dup", emulator: "a")
        let library = makeLibrary(providers: [FakeProvider(id: "a", games: [shared]), FakeProvider(id: "b", games: [shared])])
        library.scan()
        XCTAssertEqual(library.entries.count, 1)
    }

    func testTimeoutKeepsResultsOfFinishedProvidersAndPreviousEntriesOfHungOne() async {
        let hungCached = game("old-b", emulator: "b")
        let library = makeLibrary(
            providers: [FakeProvider(id: "a", games: [game("new-a", emulator: "a")]), FakeProvider(id: "b", hangs: true)],
            cached: [game("stale-a", emulator: "a"), hungCached],
            timeout: 0.05
        )
        let finished = expectation(description: "scan ends")
        library.addObserver {
            if !library.isScanning { finished.fulfill() }
        }

        library.scan()
        XCTAssertTrue(library.isScanning)
        await fulfillment(of: [finished], timeout: 5)

        XCTAssertFalse(library.isScanning)
        XCTAssertEqual(
            Set(library.entries.map(\.shortName)),
            ["new-a", "old-b"],
            "the finished provider's fresh games replace its old ones; the hung provider keeps its previous games"
        )
    }

    func testTimedOutScanDoesNotBlockTheNextScan() async {
        let hanging = FakeProvider(id: "a", hangs: true)
        let library = makeLibrary(providers: [hanging], timeout: 0.05)
        let finished = expectation(description: "scan ends")
        // The observer also fires for the second scan below.
        finished.assertForOverFulfill = false
        library.addObserver { if !library.isScanning { finished.fulfill() } }
        library.scan()
        await fulfillment(of: [finished], timeout: 5)

        hanging.hangs = false
        hanging.games = [game("fresh", emulator: "a")]
        library.scan()
        XCTAssertEqual(library.entries.map(\.shortName), ["fresh"])
    }

    func testSecondScanWhileRunningIsIgnored() {
        let library = makeLibrary(providers: [FakeProvider(id: "a", hangs: true)])
        library.scan()
        library.scan()
        XCTAssertTrue(library.isScanning)
    }
}

final class LibraryScanMergerTests: XCTestCase {
    private func game(_ name: String, emulator: String = "a", path: String? = nil) -> GameDefinition {
        .fixture(shortName: name, emulatorID: emulator, mediaPath: path ?? "/roms/\(name).zip")
    }

    func testFreshResultsWinOverPreviousForTheSameID() {
        let merged = LibraryScanMerger.merge(
            fresh: [game("x")], previous: [game("x"), game("gone")],
            mountedRoots: [], favoriteIDs: []
        )
        XCTAssertEqual(merged.entries.map(\.shortName), ["x"])
    }

    func testUnfinishedProviderKeepsItsPreviousEntries() {
        let merged = LibraryScanMerger.merge(
            fresh: [], previous: [game("kept", emulator: "b"), game("dropped", emulator: "a")],
            unfinishedEmulatorIDs: ["b"], mountedRoots: [], favoriteIDs: []
        )
        XCTAssertEqual(merged.entries.map(\.shortName), ["kept"])
    }

    func testEntriesOnDisconnectedVolumesSurviveGreyed() {
        let offline = game("offline", path: "/Volumes/gone/offline.zip")
        let merged = LibraryScanMerger.merge(fresh: [], previous: [offline], mountedRoots: [], favoriteIDs: [])
        XCTAssertEqual(merged.entries.map(\.available), [false])
    }

    func testFavoritesAreAppliedAndDuplicatesCounted() {
        let merged = LibraryScanMerger.merge(
            fresh: [game("x"), game("x")], previous: [], mountedRoots: [], favoriteIDs: [game("x").id]
        )
        XCTAssertEqual(merged.droppedDuplicates, 1)
        XCTAssertEqual(merged.entries.map(\.isFavorite), [true])
    }

    func testScanStateTracksProgress() {
        var state = LibraryScanState(generation: 3)
        XCTAssertFalse(state.isComplete(providerCount: 1))
        state.record(providerID: "a", games: [game("x")])
        XCTAssertTrue(state.isComplete(providerCount: 1))
        XCTAssertEqual(state.finishedProviderIDs, ["a"])
        XCTAssertEqual(state.accumulated.count, 1)
    }
}
