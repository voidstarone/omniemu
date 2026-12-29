import XCTest
@testable import OmniEmu

/// Collects what a fetcher delivers.
private actor Collector<Value: Sendable> {
    private(set) var values: [Value] = []
    func add(_ value: Value) { values.append(value) }
}

private struct FakeInfoAgent: InfoAgent {
    let id: String
    var displayName: String { id }
    var consoleKeys: [String]? = nil
    let answer: AgentLookup<GameMetadata>
    let calls = Collector<String>()

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        await calls.add(query.game.id)
        return answer
    }
}

final class MetadataFetcherTests: XCTestCase {
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/memfs/Support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/memfs/Cache", isDirectory: true)
    )

    // MARK: - Artwork

    func testFirstAgentWithAnImageWinsAndLowerAgentsAreNotAsked() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let http = StubHTTPClient(["https://b/1": .ok(MetadataFixtures.jpeg), "https://c/1": .ok(MetadataFixtures.png)])
        let saved = Collector<String>()
        let fetcher = ArtworkFetcher(
            agents: [
                FakeArtworkAgent(id: "a", urls: ["https://a/1", "https://a/2"]),
                FakeArtworkAgent(id: "b", urls: ["https://b/1"]),
                FakeArtworkAgent(id: "c", urls: ["https://c/1"]),
            ],
            http: http,
            resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs),
            paths: paths,
            fs: fs,
            onSaved: { _, shortName in await saved.add(shortName) }
        )

        await fetcher.fetchMissing(for: [ArtworkRequest(game: MetadataFixtures.game())])
        await fetcher.waitUntilIdle()

        XCTAssertEqual(http.requestedURLs, ["https://a/1", "https://a/2", "https://b/1"])
        XCTAssertEqual(fs.data(atPath: "/memfs/Support/artwork/mame/pacman.jpg"), MetadataFixtures.jpeg, "JPEG bytes get a .jpg name")
        let notified = await saved.values
        XCTAssertEqual(notified, ["pacman"])
    }

    func testGameWithArtworkIsSkippedAndRefreshReplacesItFromThePinnedAgent() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        fs.seed("/memfs/Support/artwork/mame/pacman.png", MetadataFixtures.png)
        let http = StubHTTPClient(["https://a/1": .ok(MetadataFixtures.png), "https://b/1": .ok(MetadataFixtures.jpeg)])
        let fetcher = ArtworkFetcher(
            agents: [FakeArtworkAgent(id: "a", urls: ["https://a/1"]), FakeArtworkAgent(id: "b", urls: ["https://b/1"])],
            http: http,
            resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs),
            paths: paths,
            fs: fs
        )
        var request = ArtworkRequest(game: MetadataFixtures.game())

        await fetcher.fetchMissing(for: [request])
        await fetcher.waitUntilIdle()
        XCTAssertEqual(http.requestedURLs, [], "artwork already on disk is not downloaded again")

        request.pinnedAgentID = "b"
        await fetcher.refresh(request)
        await fetcher.waitUntilIdle()
        XCTAssertEqual(http.requestedURLs, ["https://b/1"])
        XCTAssertNil(fs.data(atPath: "/memfs/Support/artwork/mame/pacman.png"), "the replaced image must not linger")
        XCTAssertEqual(fs.data(atPath: "/memfs/Support/artwork/mame/pacman.jpg"), MetadataFixtures.jpeg)
    }

    func testMissIsRememberedButOutageAndErrorPageAreNot() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let http = StubHTTPClient(["https://a/down": .status(503), "https://a/html": .ok(Data("<html>".utf8))])
        let fetcher = ArtworkFetcher(
            agents: [FakeArtworkAgent(id: "a", urls: ["https://a/none"])],
            http: http,
            resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs),
            paths: paths,
            fs: fs
        )
        let request = ArtworkRequest(game: MetadataFixtures.game())
        await fetcher.fetchMissing(for: [request])
        await fetcher.fetchMissing(for: [request])
        await fetcher.waitUntilIdle()
        XCTAssertEqual(http.requestedURLs.count, 1, "a game no source has is asked once per session")

        await fetcher.forgetFailures()
        await fetcher.fetchMissing(for: [request])
        await fetcher.waitUntilIdle()
        XCTAssertEqual(http.requestedURLs.count, 2, "Fetch Metadata asks again")

        let flaky = ArtworkFetcher(
            agents: [FakeArtworkAgent(id: "a", urls: ["https://a/html", "https://a/down"])],
            http: http,
            resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs),
            paths: paths,
            fs: fs
        )
        await flaky.fetchMissing(for: [request])
        await flaky.fetchMissing(for: [request])
        await flaky.waitUntilIdle()
        XCTAssertEqual(http.requestedURLs.count, 6, "an outage leaves the game retryable")
        XCTAssertNil(fs.data(atPath: "/memfs/Support/artwork/mame/pacman.png"), "an HTML page is not saved as an image")
    }

    func testGalleryOffersEveryDistinctImageInPriorityOrder() async {
        let http = StubHTTPClient([
            "https://a/1": .ok(MetadataFixtures.png),
            "https://b/1": .ok(MetadataFixtures.png),
            "https://b/2": .ok(MetadataFixtures.jpeg),
        ])
        let gallery = ArtworkGallery(
            agents: [
                FakeArtworkAgent(id: "a", urls: ["https://a/1", "https://a/missing"]),
                FakeArtworkAgent(id: "b", urls: ["https://b/1", "https://b/2"]),
            ],
            http: http
        )
        var request = ArtworkRequest(game: MetadataFixtures.game())
        request.pinnedAgentID = "a"

        var options: [ArtworkOption] = []
        for await option in gallery.options(for: request) {
            options.append(option)
        }
        XCTAssertEqual(options.map(\.sourceName), ["a", "b"], "the pin does not limit the chooser; duplicates are dropped")
        XCTAssertEqual(options.map(\.data), [MetadataFixtures.png, MetadataFixtures.jpeg])
    }

    func testGalleryAlwaysOffersTheGamesOwnArtFirstEvenWhenItsSourceIsOff() async throws {
        let disc = URL(fileURLWithPath: "/games/Wet.iso")
        let icon = try XCTUnwrap(DiscFileURL.make(image: disc, file: "PS3_GAME/ICON0.PNG"))
        let http = StubHTTPClient([
            "https://web/cover": .ok(MetadataFixtures.jpeg),
            icon.absoluteString: .ok(MetadataFixtures.png),
        ])
        let catalog = MetadataAgentCatalog(agents: [
            FakeArtworkAgent(id: "web", urls: ["https://web/cover"]),
            GameMediaArtworkAgent(),
        ])
        // The user switched the game's own art off as a download source.
        let settings = MetadataAgentSettings(disabled: ["game-media"])
        let gallery = ArtworkGallery(
            agents: catalog.artworkAgents(settings),
            http: http,
            includedArt: catalog.includedArtworkAgents
        )
        let game = MetadataFixtures.game(emulatorID: "rpcs3", consoleKey: "ps3", mediaURL: disc)

        var options: [ArtworkOption] = []
        for await option in gallery.options(for: ArtworkRequest(game: game)) {
            options.append(option)
        }
        XCTAssertEqual(options.map(\.kind), [.icon, .snap])
        XCTAssertEqual(options.map(\.sourceName), ["Game's own art (PS3 icon)", "web"])
    }

    // MARK: - Custom images

    func testResolverPrefersTheUsersImageOverADownload() throws {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        fs.seed("/memfs/Support/artwork/mame/pacman.png", MetadataFixtures.png)
        let custom = ArtworkFileStore(directory: paths.customArtworkDirectory, fs: fs)
        try custom.write(MetadataFixtures.jpeg, emulatorID: "mame", shortName: "pacman")

        let resolver = ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)
        XCTAssertEqual(resolver.url(emulatorID: "mame", shortName: "pacman")?.path, "/memfs/Support/artwork-custom/mame/pacman.jpg")

        custom.remove(emulatorID: "mame", shortName: "pacman")
        resolver.invalidate(emulatorID: "mame", shortName: "pacman")
        XCTAssertEqual(resolver.url(emulatorID: "mame", shortName: "pacman")?.path, "/memfs/Support/artwork/mame/pacman.png")
    }

    // MARK: - Info

    func testInfoFetcherSkipsAnsweredAgentsRecordsMissesAndRetriesOnlyOnRefresh() async {
        let found = FakeInfoAgent(id: "found", answer: .found(GameMetadata(year: "1980")))
        let unknown = FakeInfoAgent(id: "unknown", answer: .notFound)
        let down = FakeInfoAgent(id: "down", answer: .failed("offline"))
        let answered = FakeInfoAgent(id: "answered", answer: .found(GameMetadata(year: "2000")))
        let delivered = Collector<[FetchedMetadataRecord]>()
        let fetcher = GameInfoFetcher(
            agents: [found, unknown, down, answered],
            pause: .zero,
            deliver: { await delivered.add($0) }
        )
        let request = InfoRequest(game: MetadataFixtures.game(), answeredAgentIDs: ["answered"])

        await fetcher.fetchMissing(for: [request])
        await fetcher.fetchMissing(for: [request])
        await fetcher.refresh(request)
        await fetcher.waitUntilIdle()

        let batches = await delivered.values
        XCTAssertEqual(batches[0], [
            FetchedMetadataRecord(gameID: "mame:pacman", agentID: "found", metadata: GameMetadata(year: "1980")),
            FetchedMetadataRecord(gameID: "mame:pacman", agentID: "unknown", metadata: GameMetadata()),
        ])
        XCTAssertEqual(batches[1].map(\.agentID), ["found", "unknown", "answered"], "refresh asks every agent again")
        let downCalls = await down.calls.values
        XCTAssertEqual(downCalls.count, 2, "a failing agent is not retried by a second fetchMissing, only by refresh")
    }

    @MainActor
    func testStoreMergesByPriorityAndPersists() {
        let fs = StrictMemoryFS(requiresParentDirectories: false)
        let store = FetchedMetadataStore(paths: paths, fs: fs)
        var notifications = 0
        store.addObserver { notifications += 1 }
        store.setAgentPriority(["high", "low"])
        store.record([
            FetchedMetadataRecord(gameID: "mame:pacman", agentID: "low", metadata: GameMetadata(year: "1999", genre: "Maze")),
            FetchedMetadataRecord(gameID: "mame:pacman", agentID: "high", metadata: GameMetadata(year: "1980")),
        ])
        XCTAssertEqual(store.metadata(for: "mame:pacman"), GameMetadata(year: "1980", genre: "Maze"))
        XCTAssertEqual(store.answeredAgentIDs(for: "mame:pacman"), ["high", "low"])
        XCTAssertEqual(notifications, 2)
        store.record([FetchedMetadataRecord(gameID: "mame:pacman", agentID: "unknown", metadata: GameMetadata())])
        XCTAssertEqual(store.foundAgentIDs(for: "mame:pacman"), ["high", "low"], "an agent that did not know the game is left out")

        let reloaded = FetchedMetadataStore(paths: paths, fs: fs)
        reloaded.setAgentPriority(["low"])
        XCTAssertEqual(reloaded.metadata(for: "mame:pacman").year, "1999", "priority change re-merges stored answers")
    }
}
