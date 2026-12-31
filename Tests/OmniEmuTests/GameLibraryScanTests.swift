import Clocks
import XCTest
@testable import OmniEmu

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
        /// The answer it still owes when it hangs.
        private(set) var finishLate: (@MainActor ([GameDefinition]) -> Void)?
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
            guard !hangs else {
                finishLate = completion
                return
            }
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
        favorites: FavoriteStore? = nil,
        timeout: TimeInterval = GameLibrary.defaultScanTimeout
    ) -> GameLibrary {
        let fs = FakeFS()
        let dir = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: dir.appendingPathComponent("Support"), cacheDirectory: dir.appendingPathComponent("Caches"))
        let repository = repository ?? (try! SQLiteLibraryRepository(clock: DateClockImpl()))
        if !cached.isEmpty {
            repository.replaceAll(with: cached, scanRevision: cachedRevision)
        }
        return GameLibrary(
            providers: providers,
            favorites: favorites ?? FavoriteStore(paths: paths, fs: fs),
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

    func testAStoredLibraryFollowsTheNewDefaultWithItsData() {
        let emulators = [BackendID.mame, BackendID.duckStation, BackendID.retroArch, BackendID.libretro].map {
            EmulatorConfig(id: $0, displayName: $0, executable: "/x")
        }
        func game(_ name: String, _ emulator: String, _ path: String, _ console: String) -> GameDefinition {
            .fixture(shortName: name, emulatorID: emulator, mediaPath: path, consoleKey: console)
        }
        let set = game("hotd", BackendID.mame, "/sets/hotd.zip", "arcade")
        let disc = game("Tekken 3", BackendID.retroArch, "/discs/Tekken 3.chd", "psx")
        let picked = game("Ico", BackendID.duckStation, "/discs/Ico.chd", "ps2")
        let favorites = FavoriteStore(paths: .fixture, fs: FakeFS())
        [set, disc].forEach { favorites.toggle($0.id) }
        let library = makeLibrary(
            providers: [
                FakeProvider(id: BackendID.retroArch, games: [disc]),
                FakeProvider(id: BackendID.libretro, games: [
                    game("arcade/hotd", BackendID.libretro, "/sets/hotd.zip", "arcade"),
                    game("psx/Tekken 3", BackendID.libretro, "/discs/Tekken 3.chd", "psx"),
                ]),
            ],
            cached: [set, disc, picked], cachedRevision: 9,
            consoleEmulators: ConsoleEmulatorSelection(picks: [:], emulators: emulators), favorites: favorites
        )
        library.dataCarriers = [favorites]
        var reported = 0
        library.onNewGames = { _ in reported += 1 }

        XCTAssertTrue(library.needsLaunchScan, "stored before the default changed")
        library.scan()
        let games = library.entries.filter { $0.consoleKey != "ps2" }
        XCTAssertEqual(games.map(\.id).sorted(), ["libretro:arcade/hotd", "libretro:psx/Tekken 3"], "each once")
        XCTAssertEqual(games.map(\.isFavorite), [true, true])
        XCTAssertEqual(reported, 0, "they are not new")
    }

    func testOnlyGamesSeenForTheFirstTimeAreReportedAsNew() {
        let provider = FakeProvider(id: "a", games: [game("old", emulator: "a"), game("new", emulator: "a")])
        let library = makeLibrary(providers: [provider], cached: [game("old", emulator: "a")])
        var reported: [[String]] = []
        library.onNewGames = { reported.append($0.map(\.shortName)) }
        library.scan()
        library.scan()
        XCTAssertEqual(reported, [["new"]])
    }

    func testASlowEmulatorDoesNotHoldBackTheOnesAfterIt() async throws {
        let library = makeLibrary(
            providers: [FakeProvider(id: "slow", hangs: true), FakeProvider(id: "b", games: [game("new", emulator: "b")])],
            cached: [game("kept", emulator: "slow")],
            timeout: 0.05
        )
        library.scan()
        XCTAssertTrue(library.isScanning)
        for _ in 0 ..< 200 where library.isScanning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(Set(library.entries.map(\.shortName)), ["kept", "new"])
    }

    func testAGameThatChangedEmulatorsIsNotNew() {
        let old = GameDefinition.fixture(shortName: "Tekken 3", emulatorID: BackendID.duckStation, consoleKey: "psx")
        let moved = GameDefinition.fixture(shortName: "psx/Tekken 3", emulatorID: BackendID.libretro, consoleKey: "psx")
        let library = makeLibrary(providers: [FakeProvider(id: BackendID.libretro, games: [moved])], cached: [old])
        library.onNewGames = { _ in XCTFail("not new") }
        library.scan()
        XCTAssertEqual(library.entries.map(\.id), [moved.id])
    }

    func testPickingAnotherEmulatorMovesTheGamesAtOnce() {
        let emulators = [BackendID.duckStation, BackendID.libretro].map {
            EmulatorConfig(id: $0, displayName: $0, executable: "/x")
        }
        func crow(_ id: String) -> GameDefinition {
            .fixture(shortName: "crow", emulatorID: id, mediaPath: "/roms/crow.cue", consoleKey: "psx")
        }
        let duckStation = FakeProvider(id: BackendID.duckStation, games: [crow(BackendID.duckStation)])
        let stuck = FakeProvider(id: "stuck", hangs: true)
        let library = makeLibrary(providers: [duckStation, stuck], cached: [crow(BackendID.duckStation)])
        library.scan()
        XCTAssertTrue(library.isScanning, "a scan with the old providers is under way")

        let player = FakeProvider(id: BackendID.libretro, hangs: true)
        let picks = ConsoleEmulatorSelection(picks: ["psx": BackendID.libretro], emulators: emulators)
        library.replaceSources(LibrarySources(providers: [duckStation, player], consoleEmulators: picks))
        XCTAssertEqual(library.entries, [], "nothing left that would start DuckStation")

        player.hangs = false
        player.games = [crow(BackendID.libretro)]
        library.replaceSources(LibrarySources(providers: [duckStation, player], consoleEmulators: picks))
        XCTAssertEqual(library.entries.map(\.emulatorID), [BackendID.libretro])
        XCTAssertFalse(library.isScanning)
        XCTAssertFalse(library.needsLaunchScan)
    }

    private final class RunningLauncher: GameLauncher {
        var isRunning = true
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        var terminations = 0
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool { false }
        func terminate() { terminations += 1 }
    }

    private final class RunningProvider: EmulatorProvider {
        let id = "old"
        let displayName = "old"
        let running = RunningLauncher()
        var launcher: GameLauncher { running }
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) { completion([]) }
    }

    func testAGameRunningThroughAReplacedProviderCanStillBeQuit() {
        let old = RunningProvider()
        let library = makeLibrary(providers: [])
        library.replaceSources(LibrarySources(providers: [old]))
        library.replaceSources(LibrarySources())
        GameLaunchService(library: library).terminateRunningGames()
        XCTAssertEqual(old.running.terminations, 1)
        var ranWhenIdle = false
        GameLaunchService(library: library).whenIdle { ranWhenIdle = true }
        XCTAssertFalse(ranWhenIdle, "a game is running")

        old.running.isRunning = false
        XCTAssertTrue(library.activeLaunchers.isEmpty)
        GameLaunchService(library: library).whenIdle { ranWhenIdle = true }
        XCTAssertTrue(ranWhenIdle)
    }

    func testOtherArgumentsSwapTheProvidersWithoutAScan() {
        let library = makeLibrary(providers: [], cached: [game("a", emulator: "a")])
        library.replaceSources(LibrarySources(providers: [FakeProvider(id: "a", hangs: true)]), rescan: false)
        XCTAssertFalse(library.isScanning)
        XCTAssertEqual(library.entries.map(\.shortName), ["a"])
        XCTAssertNotNil(library.launcher(for: "a"))
    }

    func testScanningAConsoleRunsOnlyTheEmulatorsThatFindItsGames() {
        let duckStation = FakeProvider(id: BackendID.duckStation)
        let pcsx2 = FakeProvider(id: BackendID.pcsx2)
        let library = makeLibrary(
            providers: [duckStation, pcsx2],
            consoleEmulators: ConsoleEmulatorSelection(picks: [:], emulators: [BackendID.duckStation, BackendID.pcsx2].map {
                EmulatorConfig(id: $0, displayName: $0, executable: "/x")
            })
        )
        duckStation.games = [.fixture(shortName: "tekken", emulatorID: BackendID.duckStation, consoleKey: "psx")]
        pcsx2.games = [.fixture(shortName: "black", emulatorID: BackendID.pcsx2, consoleKey: "ps2")]

        library.scan(consoleKey: "psx")
        XCTAssertEqual(library.entries.map(\.shortName), ["tekken"])
        library.scan(consoleKey: "ps2")
        XCTAssertEqual(library.entries.map(\.shortName), ["black", "tekken"], "the other console's games stay")

        XCTAssertFalse(library.canScan(consoleKey: "saturn"))
        library.scan(consoleKey: "saturn")
        XCTAssertFalse(library.isScanning)
    }

    func testAConsoleOnlyItsGamesNameScansTheEmulatorThatListsThem() {
        let provider = FakeProvider(id: "a")
        let stored = GameDefinition.fixture(shortName: "old", emulatorID: "a", mediaPath: "/roms/old.zip", consoleKey: "coco")
        let library = makeLibrary(providers: [provider], cached: [stored])
        library.scan(consoleKey: "coco")
        XCTAssertEqual(library.entries, [], "scanned: the file is gone")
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
        let repository = try! SQLiteLibraryRepository(clock: DateClockImpl())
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
        let legacy = JSONLibraryRepository(fileURL: URL(fileURLWithPath: "/omniemu-tests/library.json"), fs: fs)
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

    func testGamesFoundAfterTheScanTimedOutStillList() async throws {
        let slow = FakeProvider(id: "b", hangs: true)
        let library = makeLibrary(
            providers: [FakeProvider(id: "a", games: [game("quick", emulator: "a")]), slow],
            cached: [game("gone", emulator: "b")], cachedRevision: 0,
            timeout: 0.05
        )
        let finished = expectation(description: "scan ends")
        finished.assertForOverFulfill = false
        library.addObserver { if !library.isScanning { finished.fulfill() } }
        library.scan()
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(Set(library.entries.map(\.shortName)), ["quick", "gone"])
        XCTAssertTrue(library.needsLaunchScan)

        let deliver = try XCTUnwrap(slow.finishLate)
        deliver([game("slow", emulator: "b")])
        XCTAssertEqual(Set(library.entries.map(\.shortName)), ["quick", "slow"])
        XCTAssertFalse(library.isScanning)
        XCTAssertFalse(library.needsLaunchScan, "every emulator has reported")

        deliver([])
        XCTAssertEqual(library.entries.count, 2, "it reports once")
    }

    func testLateGamesOfAnOlderScanAreIgnored() async throws {
        let slow = FakeProvider(id: "a", hangs: true)
        let library = makeLibrary(providers: [slow], timeout: 0.05)
        let finished = expectation(description: "scan ends")
        finished.assertForOverFulfill = false
        library.addObserver { if !library.isScanning { finished.fulfill() } }
        library.scan()
        await fulfillment(of: [finished], timeout: 5)
        let late = try XCTUnwrap(slow.finishLate)

        slow.hangs = false
        slow.games = [game("fresh", emulator: "a")]
        library.scan()
        late([game("stale", emulator: "a")])
        XCTAssertEqual(library.entries.map(\.shortName), ["fresh"])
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
            places: MediaPlaces(), favoriteIDs: []
        )
        XCTAssertEqual(merged.entries.map(\.shortName), ["x"])
    }

    func testUnfinishedProviderKeepsItsPreviousEntries() {
        let merged = LibraryScanMerger.merge(
            fresh: [], previous: [game("kept", emulator: "b"), game("dropped", emulator: "a")],
            unfinishedEmulatorIDs: ["b"], places: MediaPlaces(), favoriteIDs: []
        )
        XCTAssertEqual(merged.entries.map(\.shortName), ["kept"])
    }

    func testEntriesOnDisconnectedVolumesSurviveGreyed() {
        let offline = game("offline", path: "/Volumes/gone/offline.zip")
        let merged = LibraryScanMerger.merge(fresh: [], previous: [offline], places: MediaPlaces(), favoriteIDs: [])
        XCTAssertEqual(merged.entries.map(\.available), [false])
    }

    private let places = MediaPlaces(mounted: ["/Volumes/share", "/Volumes/usb"], network: ["/Volumes/share"])

    private func merge(_ paths: [String], places: MediaPlaces? = nil, previous: [GameDefinition] = []) -> [GameDefinition] {
        LibraryScanMerger.merge(
            fresh: paths.map { path in
                let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                return .fixture(shortName: name, title: name, emulatorID: "a", mediaPath: path, consoleKey: "psx")
            },
            previous: previous, places: places ?? self.places, favoriteIDs: []
        ).entries
    }

    func testACopyOnThisMacIsPlayedWhateverWasFoundFirst() {
        for paths in [["/Volumes/share/A (USA).cue", "/games/A (USA).chd"], ["/games/A (USA).chd", "/Volumes/share/A (USA).cue"]] {
            XCTAssertEqual(merge(paths).map(\.mediaURL.path), ["/games/A (USA).chd"])
        }
        XCTAssertEqual(merge(["/Volumes/share/A.cue", "/Volumes/usb/A.cue"]).map(\.mediaURL.path), ["/Volumes/usb/A.cue"])
    }

    /// Under another name the listing stays the same game, with its favorite
    /// and history, and only boots the other file.
    func testACopyUnderAnotherNameIsPlayedByTheSameListing() throws {
        let listing = try XCTUnwrap(merge(["/Volumes/share/A (Europe).cue", "/Volumes/usb/A (Europe) (Rev 1).cue"]).first)
        XCTAssertEqual(listing.shortName, "A (Europe)")
        XCTAssertEqual(listing.mediaURL.path, "/Volumes/usb/A (Europe) (Rev 1).cue")
        XCTAssertEqual(listing.mediaChoices.count, 2)
        XCTAssertEqual(GameGrouping.grouped([listing], places: places), [listing])
    }

    func testAnotherRegionOrDiscIsNoCopy() {
        XCTAssertEqual(merge(["/Volumes/share/A (Europe).cue", "/Volumes/usb/A (USA).cue"]).map(\.mediaURL.path), ["/Volumes/share/A (Europe).cue"])
        XCTAssertEqual(
            merge(["/Volumes/share/A (USA) (Disc 1).cue", "/games/A (USA) (Disc 2).cue"]).map(\.mediaURL.path),
            ["/Volumes/share/A (USA) (Disc 1).cue"]
        )
    }

    func testADemoOrATranslationIsNoCopy() {
        for other in ["A (USA) (Demo)", "A (USA) [T-En by B]", "A (USA) (Beta 2)", "A (USA, Europe)", "A"] {
            XCTAssertEqual(
                merge(["/Volumes/share/A (USA).cue", "/Volumes/usb/\(other).cue"]).first { $0.mediaChoices.count == 2 }?.mediaURL.path,
                "/Volumes/share/A (USA).cue", other
            )
        }
    }

    func testTheShareIsPlayedWhileTheDriveWithTheCopyIsGone() {
        let unplugged = MediaPlaces(mounted: ["/Volumes/share"], network: ["/Volumes/share"])
        let before = merge(["/Volumes/usb/A (USA).cue"])
        let listed = merge(["/Volumes/share/A (USA) (Rev 1).cue"], places: unplugged, previous: before)
        XCTAssertEqual(listed.map(\.mediaURL.path), ["/Volumes/share/A (USA) (Rev 1).cue"])
        XCTAssertEqual(listed.map(\.available), [true])
    }

    func testAChoiceInGetInfoFollowsToTheCopyOnThisMac() throws {
        let listing = try XCTUnwrap(merge(["/games/A (USA).chd", "/games/A (Europe).cue"]).first)
        XCTAssertEqual(listing.mediaURL.path, "/games/A (Europe).cue")
        var overrides = GameInfoOverrides()
        overrides.mediaPath = "/Volumes/share/A (USA).cue"
        XCTAssertEqual(listing.applying(overrides).mediaURL.path, "/games/A (USA).chd")
    }

    func testFavoritesAreAppliedAndDuplicatesCounted() {
        let merged = LibraryScanMerger.merge(
            fresh: [game("x"), game("x")], previous: [], places: MediaPlaces(), favoriteIDs: [game("x").id]
        )
        XCTAssertEqual(merged.droppedDuplicates, 1)
        XCTAssertEqual(merged.entries.map(\.isFavorite), [true])
    }

    func testScanStateTracksProgress() {
        var state = LibraryScanState(generation: 3)
        XCTAssertFalse(state.isComplete(providerIDs: ["a", "b"]))
        state.record(providerID: "b", games: [game("y", emulator: "b")])
        XCTAssertFalse(state.isComplete(providerIDs: ["a", "b"]))
        state.record(providerID: "a", games: [game("x")])
        XCTAssertTrue(state.isComplete(providerIDs: ["a", "b"]))
        XCTAssertEqual(state.finishedProviderIDs, ["a", "b"])
        XCTAssertEqual(state.accumulated(providerIDs: ["a", "b"]).map(\.shortName), ["x", "y"], "not in finishing order")
    }
}
