import XCTest
@testable import mamer

/// Records what the pipeline reports, in order.
@MainActor
private final class RecordingWorkReporter: MetadataWorkReporting {
    private(set) var events: [String] = []

    func queue(_ gameIDs: [String], for stage: MetadataWorkStage) {
        events.append("queue \(stage) \(gameIDs.joined(separator: ","))")
    }

    func begin(_ gameID: String, stage: MetadataWorkStage) {
        events.append("begin \(stage) \(gameID)")
    }

    func finish(_ gameID: String, stage: MetadataWorkStage) {
        events.append("finish \(stage) \(gameID)")
    }
}

private struct AnsweringInfoAgent: InfoAgent {
    let id: String
    var displayName: String { id }
    var consoleKeys: [String]? = nil

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        .notFound
    }
}

@MainActor
final class LibraryScanProgressTests: XCTestCase {
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/memfs/Support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/memfs/Cache", isDirectory: true)
    )

    // MARK: - Model

    func testGameGoesFromQueuedToProcessingToReadyAndTheRunEnds() {
        let progress = LibraryScanProgressImpl()
        XCTAssertFalse(progress.summary.isActive)

        progress.queue(["a", "b"], for: .artwork)
        XCTAssertEqual(progress.state(for: "a"), .queued)
        XCTAssertEqual(progress.summary, LibraryScanSummary(stage: nil, completedGames: 0, totalGames: 2))

        progress.begin("a", stage: .artwork)
        XCTAssertEqual(progress.state(for: "a"), .processing)
        XCTAssertEqual(progress.summary.stage, .artwork)

        progress.finish("a", stage: .artwork)
        XCTAssertNil(progress.state(for: "a"), "ready games have no state")
        XCTAssertEqual(progress.summary.completedGames, 1)
        XCTAssertTrue(progress.summary.isActive)

        progress.begin("b", stage: .artwork)
        progress.finish("b", stage: .artwork)
        XCTAssertNil(progress.state(for: "b"))
        XCTAssertEqual(progress.summary, .idle, "everything vanishes once all work is done")
    }

    func testGameWaitsUntilEveryStageIsDone() {
        let progress = LibraryScanProgressImpl()
        progress.queue(["a"], for: .artwork)
        progress.queue(["a"], for: .info)

        progress.begin("a", stage: .artwork)
        progress.finish("a", stage: .artwork)
        XCTAssertEqual(progress.state(for: "a"), .queued, "still waiting for its info")
        XCTAssertEqual(progress.summary.completedGames, 0)

        progress.begin("a", stage: .info)
        progress.finish("a", stage: .info)
        XCTAssertNil(progress.state(for: "a"))
    }

    func testOverlappingBatchesNeedOneFinishEach() {
        let progress = LibraryScanProgressImpl()
        progress.queue(["a"], for: .artwork)
        progress.queue(["a"], for: .artwork)
        progress.begin("a", stage: .artwork)
        progress.finish("a", stage: .artwork)
        XCTAssertEqual(progress.state(for: "a"), .queued)
        XCTAssertEqual(progress.summary.totalGames, 1, "counts are per game, not per batch")

        progress.finish("a", stage: .artwork)
        XCTAssertNil(progress.state(for: "a"))
        XCTAssertFalse(progress.summary.isActive)
    }

    func testWorkThatWasNeverQueuedIsIgnored() {
        let progress = LibraryScanProgressImpl()
        var changes: [LibraryScanChange] = []
        progress.addObserver { changes.append($0) }

        progress.begin("a", stage: .artwork)
        progress.finish("a", stage: .artwork)

        XCTAssertNil(progress.state(for: "a"))
        XCTAssertFalse(progress.summary.isActive)
        XCTAssertTrue(changes.isEmpty, "a Get Info refresh is not library progress")
    }

    func testObserversHearOnlyTheGamesWhoseStateChanged() {
        let progress = LibraryScanProgressImpl()
        var changes: [LibraryScanChange] = []
        progress.addObserver { changes.append($0) }

        progress.queue(["a", "b"], for: .artwork)
        progress.queue(["a"], for: .info)
        progress.begin("a", stage: .artwork)
        progress.finish("a", stage: .artwork)

        XCTAssertEqual(changes.map(\.changedGameIDs), [["a", "b"], [], ["a"], ["a"]])
        XCTAssertEqual(changes.last?.summary.totalGames, 2)
    }

    func testMediaWalkShowsAloneAndANewRunCountsFromZero() {
        let progress = LibraryScanProgressImpl()
        progress.setScanningFiles(true)
        XCTAssertTrue(progress.summary.isActive)
        XCTAssertEqual(progress.summary.totalGames, 0)

        progress.setScanningFiles(false)
        progress.queue(["a", "b"], for: .artwork)
        for id in ["a", "b"] { progress.finish(id, stage: .artwork) }
        XCTAssertEqual(progress.summary, .idle)

        // Rescan: the next run starts over.
        progress.setScanningFiles(true)
        progress.queue(["c"], for: .matching)
        progress.setScanningFiles(false)
        XCTAssertEqual(progress.summary, LibraryScanSummary(stage: nil, completedGames: 0, totalGames: 1))
    }

    func testRescanWhileWorkIsRunningKeepsCountsAndStillClears() {
        let progress = LibraryScanProgressImpl()
        progress.queue(["a"], for: .artwork)
        progress.setScanningFiles(true)
        progress.queue(["a", "b"], for: .artwork)
        progress.setScanningFiles(false)
        XCTAssertEqual(progress.summary.totalGames, 2)

        for _ in 0..<2 { progress.finish("a", stage: .artwork) }
        progress.finish("b", stage: .artwork)
        XCTAssertEqual(progress.summary, .idle)
        XCTAssertNil(progress.state(for: "a"))
    }

    // MARK: - Text and tile mapping

    func testBarTextIsIndeterminateWhileWalkingAndCountsGamesAfter() {
        XCTAssertNil(LibraryScanProgressText.bar(for: .idle))
        XCTAssertEqual(
            LibraryScanProgressText.bar(for: LibraryScanSummary(isScanningFiles: true)),
            LibraryScanBarContent(text: "Scanning game folders…", fraction: nil)
        )
        XCTAssertEqual(
            LibraryScanProgressText.bar(for: LibraryScanSummary(stage: .artwork, completedGames: 12, totalGames: 33)),
            LibraryScanBarContent(text: "Downloading artwork — 12 of 33 games", fraction: 12.0 / 33.0)
        )
    }

    func testTileStatesMapToOverlayAndVoiceOverText() {
        XCTAssertEqual(LibraryScanProgressText.overlay(for: .queued), "Queued")
        XCTAssertEqual(LibraryScanProgressText.overlay(for: .processing), "Updating…")
        XCTAssertEqual(LibraryScanProgressText.accessibilityValue(for: .queued), "Waiting for artwork and details")
        XCTAssertEqual(LibraryScanProgressText.accessibilityValue(for: .processing), "Updating artwork and details")
        XCTAssertNil(LibraryScanProgressText.accessibilityValue(for: nil))
    }

    // MARK: - Pipeline reporting

    func testArtworkFetcherReportsEachGameOfABatchButNotAPlainRefresh() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let reporter = RecordingWorkReporter()
        let fetcher = ArtworkFetcher(
            agents: [FakeArtworkAgent(id: "a", urls: ["https://a/none"])],
            http: StubHTTPClient([:]),
            resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs),
            paths: paths,
            fs: fs,
            progress: reporter
        )
        let game = ArtworkRequest(game: MetadataFixtures.game())
        let bios = ArtworkRequest(game: MetadataFixtures.game(shortName: "neogeo", isBios: true))

        let needed = await fetcher.needingDownload([game, bios])
        XCTAssertEqual(needed.map(\.game.id), ["mame:pacman"], "bios sets have no artwork to wait for")

        await fetcher.fetchMissing(for: needed)
        await fetcher.refresh(game)
        await fetcher.refresh(game, reportsProgress: true)
        await fetcher.waitUntilIdle()

        XCTAssertEqual(reporter.events, [
            "begin artwork mame:pacman", "finish artwork mame:pacman",
            "begin artwork mame:pacman", "finish artwork mame:pacman",
        ], "a miss is finished work; the unreported refresh says nothing")
        let neededAfterMiss = await fetcher.needingDownload([game])
        XCTAssertTrue(neededAfterMiss.isEmpty)
    }

    func testInfoFetcherSkipsAnsweredGamesAndReportsTheRest() async {
        let reporter = RecordingWorkReporter()
        let fetcher = GameInfoFetcher(
            agents: [AnsweringInfoAgent(id: "x")],
            pause: .zero,
            deliver: { _ in },
            progress: reporter
        )
        let fresh = InfoRequest(game: MetadataFixtures.game())
        let answered = InfoRequest(game: MetadataFixtures.game(shortName: "galaga"), answeredAgentIDs: ["x"])

        let needed = await fetcher.needingLookup([fresh, answered])
        XCTAssertEqual(needed.map(\.game.id), ["mame:pacman"])

        await fetcher.fetchMissing(for: needed)
        await fetcher.waitUntilIdle()
        XCTAssertEqual(reporter.events, ["begin info mame:pacman", "finish info mame:pacman"])
        let neededAgain = await fetcher.needingLookup([fresh])
        XCTAssertTrue(neededAgain.isEmpty, "asked this session")
    }
}
