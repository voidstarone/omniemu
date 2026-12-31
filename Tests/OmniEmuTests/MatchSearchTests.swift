import Clocks
import XCTest
@testable import OmniEmu

final class MatchSearchTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    // MARK: - TitleSearch

    func testRankPutsExactThenPrefixThenContaining() {
        let titles = ["Time Crisis 3", "Crisis Zone", "Time Crisis II (USA)", "Time Crisis", "Project Titan"]
        XCTAssertEqual(
            TitleSearch.rank(titles, query: "time crisis", titles: { [$0] }),
            ["Time Crisis", "Time Crisis 3", "Time Crisis II (USA)"]
        )
    }

    func testQueryWordsMatchWordStartsAndIgnorePunctuation() {
        let titles = ["Ratchet & Clank 2", "Ratchet - Gladiator", "Operative, The - No One Lives Forever"]
        XCTAssertEqual(TitleSearch.rank(titles, query: "ratch and clank", titles: { [$0] }), ["Ratchet & Clank 2"])
        XCTAssertEqual(TitleSearch.rank(titles, query: "the operative", titles: { [$0] }), ["Operative, The - No One Lives Forever"])
        XCTAssertEqual(TitleSearch.rank(titles, query: "   ", titles: { [$0] }), [])
    }

    func testTyposAndMissingWordsStillFindTitlesBelowFullMatches() {
        let titles = [
            "Shadow of the Colossus (USA)", "Shadow of the Colossus + Ico (Europe)", "Shadow Hearts (USA)",
            "Journey Collector's Edition (USA)", "Time Crisis 3 (USA)",
        ]
        XCTAssertEqual(
            TitleSearch.rank(titles, query: "shadow of the colosus", titles: { [$0] }),
            ["Shadow of the Colossus (USA)", "Shadow of the Colossus + Ico (Europe)"]
        )
        XCTAssertEqual(TitleSearch.rank(titles, query: "Journey Collectors Edition", titles: { [$0] }), ["Journey Collector's Edition (USA)"])
        XCTAssertEqual(TitleSearch.rank(titles, query: "time crisis 2", titles: { [$0] }), [])
    }

    func testSimilarityPairsWordsAndNeverFuzzesNumbers() {
        XCTAssertEqual(TitleSearch.similarity(["motorstorm"], ["motorstorm"]), 1)
        XCTAssertEqual(TitleSearch.similarity(["colosus"], ["colossus"]), 0.8)
        XCTAssertEqual(TitleSearch.similarity(["ridge", "racer", "4"], ["ridge", "racer", "5"]), 2 * 2 / 6.0)
        XCTAssertEqual(TitleSearch.similarity(["ico"], ["ice"]), 0)
        XCTAssertEqual(TitleSearch.similarity([], ["x"]), 0)
    }

    func testRankingAWholeConsoleListStaysQuick() {
        let titles = (0 ..< 10000).map { "Some Game Title Number \($0) (USA) (En,Fr,De)" }
        measure {
            _ = TitleSearch.rank(titles, query: "shadow of the colosus", titles: { [$0] })
        }
    }

    func testSequelNumeralsMatchEitherSpelling() {
        let titles = ["Time Crisis II (USA)", "Time Crisis 3"]
        XCTAssertEqual(TitleSearch.rank(titles, query: "time crisis 2", titles: { [$0] }), ["Time Crisis II (USA)"])
        XCTAssertEqual(TitleSearch.key("Time Crisis 2"), TitleSearch.key("Time Crisis II"))
    }

        func testAlternateTitleCounts() {
        let entry = DiscCatalogEntry(serial: "SLPM-66550", title: "ゴッドハンド", alternateTitle: "God Hand")
        XCTAssertEqual(TitleSearch.rank([entry], query: "god hand", titles: \.searchTitles), [entry])
    }

    // MARK: - Disc catalogs

    func testGameIndexCatalogKeepsDistinctEnglishNamesOnly() {
        let yaml = """
        SLPM-66550:
          name: "GOD HAND"
          name-en: "God Hand"
          region: "NTSC-J"
        SLES-51474:
          name: "BloodRayne"
          region: "PAL-M4"
        SLPM-12345:
          name: "Ninja"
          name-en: "Shinobi"
        """
        XCTAssertEqual(GameIndexStore.catalogEntries(yaml), [
            DiscCatalogEntry(serial: "SLPM-66550", title: "GOD HAND", alternateTitle: nil, region: "NTSC-J"),
            DiscCatalogEntry(serial: "SLES-51474", title: "BloodRayne", alternateTitle: nil, region: "PAL-M4"),
            DiscCatalogEntry(serial: "SLPM-12345", title: "Ninja", alternateTitle: "Shinobi", region: nil),
        ])
    }

    func testDuckStationCatalogPrefersSaveNameAndSkipsNestedFields() {
        let yaml = """
        SLPS-03086:
          name: "'98 Koshien"
          metadata:
            publisher: "Magical Company"
            name: "not the title"
        SLUS-00481:
          name: "Point Blank"
          saveName: "Point Blank (USA)"
        """
        XCTAssertEqual(DuckStationGameDB.catalogEntries(yaml), [
            DiscCatalogEntry(serial: "SLPS-03086", title: "'98 Koshien"),
            DiscCatalogEntry(serial: "SLUS-00481", title: "Point Blank (USA)"),
        ])
    }

    func testDiscCatalogSourceMatchesBySerialAndPinsSerialCovers() async {
        let source = DiscCatalogMatchSource(
            displayName: "PCSX2 game index",
            consoleKey: "ps2",
            catalog: DiscCatalog(load: { [DiscCatalogEntry(serial: "SLES-51474", title: "BloodRayne", region: "PAL-M4")] }),
            missingHint: "missing",
            covers: SerialCoverAgent()
        )
        let game = MetadataFixtures.game(emulatorID: "pcsx2", title: "Bloodrayne", consoleKey: "ps2")
        XCTAssertTrue(source.supports(game))
        XCTAssertFalse(source.supports(MetadataFixtures.game()))

        let outcome = await source.search("bloodrayne", for: game)
        XCTAssertEqual(outcome, .found([MatchCandidate(
            title: "BloodRayne",
            detail: "SLES-51474 · PAL-M4",
            sourceName: "PCSX2 game index",
            matchName: "SLES-51474",
            agentID: SerialCoverAgent().id,
            link: URL(string: "https://github.com/xlenore/ps2-covers/blob/main/covers/default/SLES-51474.jpg")
        )]))
    }

    func testDiscCatalogSourceWithoutDatabaseFails() async {
        let source = DiscCatalogMatchSource(displayName: "X", consoleKey: "ps2", catalog: DiscCatalog(load: { [] }), missingHint: "missing", covers: SerialCoverAgent())
        let outcome = await source.search("x", for: MetadataFixtures.game(consoleKey: "ps2"))
        XCTAssertEqual(outcome, .failed("missing"))
    }

    // MARK: - libretro index

    private let rootURL = "https://api.github.com/repos/libretro-thumbnails/Sony_-_PlayStation_2/git/trees/master"
    private let boxartsURL = "https://api.github.com/repos/libretro-thumbnails/Sony_-_PlayStation_2/git/trees/b1"
    private let snapsURL = "https://api.github.com/repos/libretro-thumbnails/Sony_-_PlayStation_2/git/trees/s1"

    private func tree(_ items: [(String, String, String)]) -> HTTPResponse {
        let json = items.map { #"{"path":"\#($0.0)","type":"\#($0.1)","sha":"\#($0.2)"}"# }.joined(separator: ",")
        return .ok(Data(#"{"tree":[\#(json)]}"#.utf8))
    }

    private func stubbedGitHub() -> StubHTTPClient {
        StubHTTPClient([
            rootURL: tree([("Named_Boxarts", "tree", "b1"), ("Named_Snaps", "tree", "s1"), (".gitignore", "blob", "g")]),
            boxartsURL: tree([("Time Crisis II (USA).png", "blob", "1"), ("God Hand (USA).png", "blob", "2")]),
            snapsURL: tree([("Time Crisis II (USA).png", "blob", "3"), ("readme.txt", "blob", "4")]),
        ])
    }

    private func temporaryDirectory() -> URL {
        let url = fs.temporaryDirectory.appendingPathComponent("omniemu-libretro-\(UUID().uuidString)")
        addTeardownBlock { [fs] in try? fs.removeItem(at: url) }
        return url
    }

    func testLibretroIndexListsImageFoldersAndCachesToDisk() async {
        let directory = temporaryDirectory()
        let http = stubbedGitHub()
        let index = LibretroThumbnailIndex(http: http, cacheDirectory: directory, fs: fs, clock: DateClockImpl())

        let names = try? await index.names(system: "Sony - PlayStation 2").get()
        XCTAssertEqual(names, [
            LibretroThumbnailName(name: "God Hand (USA)", folders: ["Named_Boxarts"]),
            LibretroThumbnailName(name: "Time Crisis II (USA)", folders: ["Named_Boxarts", "Named_Snaps"]),
        ])

        // A new index (next launch) reads the fresh disk cache, not GitHub.
        let offline = StubHTTPClient()
        let reread = LibretroThumbnailIndex(http: offline, cacheDirectory: directory, fs: fs, clock: DateClockImpl())
        let cached = try? await reread.names(system: "Sony - PlayStation 2").get()
        XCTAssertEqual(cached, names)
        XCTAssertEqual(offline.requestedURLs, [])
    }

    func testStaleLibretroCacheStillAnswersWhenGitHubFails() async {
        let directory = temporaryDirectory()
        let first = LibretroThumbnailIndex(http: stubbedGitHub(), cacheDirectory: directory, fs: fs, clock: DateClockImpl())
        _ = await first.names(system: "Sony - PlayStation 2")

        let later = Date().addingTimeInterval(30 * 24 * 3600)
        let offline = StubHTTPClient([rootURL: .status(403)])
        let stale = LibretroThumbnailIndex(http: offline, cacheDirectory: directory, fs: fs, clock: StubDateClock { later })
        let names = try? await stale.names(system: "Sony - PlayStation 2").get()
        XCTAssertEqual(names?.count, 2)
        XCTAssertEqual(offline.requestedURLs, [rootURL])
    }

    func testLibretroSourceOffersExactImageNamesPinnedToLibretro() async {
        let agent = LibretroThumbnailsAgent(thumbnailSystems: [:])
        let source = LibretroIndexMatchSource(
            thumbnails: agent,
            index: LibretroThumbnailIndex(http: stubbedGitHub(), cacheDirectory: temporaryDirectory(), fs: fs, clock: DateClockImpl())
        )
        let game = MetadataFixtures.game(emulatorID: "pcsx2", title: "Time Crisis 2", consoleKey: "ps2")
        let outcome = await source.search("time crisis", for: game)
        XCTAssertEqual(outcome, .found([MatchCandidate(
            title: "Time Crisis II (USA)",
            detail: "Box art, Screenshot",
            sourceName: agent.displayName,
            matchName: "Time Crisis II (USA)",
            agentID: agent.id,
            link: URL(string: "https://github.com/libretro-thumbnails/Sony_-_PlayStation_2/blob/master/Named_Boxarts/Time%20Crisis%20II%20(USA).png")
        )]))
    }

    func testLibretroRateLimitIsReported() async {
        let index = LibretroThumbnailIndex(http: StubHTTPClient([rootURL: .status(403)]), cacheDirectory: temporaryDirectory(), fs: fs, clock: DateClockImpl())
        let result = await index.names(system: "Sony - PlayStation 2")
        guard case .failure(.unreachable(let message)) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("limit"))
    }

    // MARK: - GameTDB PS3 titles

    private let gameTDBList = """
    TITLES = https://www.gametdb.com (type: PS3 language: EN version: 20261211145620)
    NPEB00435 = Beyond Good and Evil HD
    NPUB30394 = Beyond Good & Evil HD
    BCUS98128 = Time Crisis: Razing Storm
    """

    func testGameTDBListParsesTitleIdsWithRegions() {
        XCTAssertEqual(GameTDBTitleList.parse(gameTDBList), [
            DiscCatalogEntry(serial: "NPEB-00435", title: "Beyond Good and Evil HD", region: "Europe"),
            DiscCatalogEntry(serial: "NPUB-30394", title: "Beyond Good & Evil HD", region: "USA"),
            DiscCatalogEntry(serial: "BCUS-98128", title: "Time Crisis: Razing Storm", region: "USA"),
        ])
    }

    func testGameTDBListCachesToDiskAndServesStaleWhenOffline() async {
        let cacheFile = temporaryDirectory().appendingPathComponent("gametdb-ps3.json")
        let online = StubHTTPClient([GameTDBTitleList.url.absoluteString: .ok(Data(gameTDBList.utf8))])
        let first = await GameTDBTitleList(http: online, cacheFile: cacheFile, fs: fs, clock: DateClockImpl()).entries()
        XCTAssertEqual(first.count, 3)

        let offline = StubHTTPClient()
        let fresh = await GameTDBTitleList(http: offline, cacheFile: cacheFile, fs: fs, clock: DateClockImpl()).entries()
        XCTAssertEqual(fresh, first)
        XCTAssertEqual(offline.requestedURLs, [])

        let later = Date().addingTimeInterval(30 * 24 * 3600)
        let stale = await GameTDBTitleList(http: offline, cacheFile: cacheFile, fs: fs, clock: StubDateClock { later }).entries()
        XCTAssertEqual(stale, first)
        XCTAssertEqual(offline.requestedURLs, [GameTDBTitleList.url.absoluteString])
    }

    func testGameTDBSourceFindsPSNTitlesPinnedToGameTDB() async {
        let entries = GameTDBTitleList.parse(gameTDBList)
        let source = DiscCatalogMatchSource(
            displayName: "GameTDB PS3 titles",
            consoleKey: "ps3",
            catalog: DiscCatalog(load: { entries }),
            missingHint: "",
            covers: GameTDBAgent(database: NoGameTDBLookup())
        )
        let game = MetadataFixtures.game(emulatorID: "rpcs3", title: "Beyond Good & Evil HD", consoleKey: "ps3")
        let outcome = await source.search("Beyond Good & Evil HD", for: game)
        guard case .found(let candidates) = outcome else { return XCTFail("expected matches") }
        XCTAssertEqual(candidates.map(\.matchName), ["NPUB-30394", "NPEB-00435"])
        XCTAssertEqual(candidates.first?.agentID, GameTDBAgent(database: NoGameTDBLookup()).id)
        XCTAssertEqual(candidates.first?.link, URL(string: "https://www.gametdb.com/PS3/NPUB30394"))
    }

    func testEmptyCatalogReadIsRetried() async {
        let attempts = Counter()
        let catalog = DiscCatalog(load: { await attempts.increment() == 1 ? [] : [DiscCatalogEntry(serial: "NPUB-30394", title: "X")] })
        let firstRead = await catalog.all()
        let secondRead = await catalog.all()
        XCTAssertEqual(firstRead, [])
        XCTAssertEqual(secondRead.count, 1)
    }

    private actor Counter {
        private var value = 0
        func increment() -> Int {
            value += 1
            return value
        }
    }

    // MARK: - Catalog and panel text

    func testCatalogSearchesOnlySupportingSources() async {
        let ps2 = DiscCatalogMatchSource(
            displayName: "PS2", consoleKey: "ps2",
            catalog: DiscCatalog(load: { [DiscCatalogEntry(serial: "SLUS-21503", title: "God Hand")] }), missingHint: "",
            covers: SerialCoverAgent()
        )
        let psx = DiscCatalogMatchSource(displayName: "PSX", consoleKey: "psx", catalog: DiscCatalog(load: { [] }), missingHint: "", covers: SerialCoverAgent())
        let catalog = MatchSearchCatalog(sources: [ps2, psx])
        var sources: [String] = []
        for await batch in catalog.search("god", for: MetadataFixtures.game(consoleKey: "ps2")) {
            sources.append(batch.sourceName)
        }
        XCTAssertEqual(sources, ["PS2"])
    }

    func testInitialQueryDropsTagsAndIgnoresSerialOverride() {
        let game = MetadataFixtures.game(title: "Bloodrayne (Eu) [!]", consoleKey: "ps2")
        XCTAssertEqual(GameInfoText.matchSearchQuery(for: game, matchName: nil), "Bloodrayne")
        XCTAssertEqual(GameInfoText.matchSearchQuery(for: game, matchName: "SLES-51474"), "Bloodrayne")
        XCTAssertEqual(GameInfoText.matchSearchQuery(for: game, matchName: "Blood Rayne"), "Blood Rayne")
    }

    /// The repositories are named with underscores; libretro's system
    /// directories keep spaces. Spaces in the URL answer 404.
    func testLibretroConsoleURLsUseTheRepositoryName() {
        let agent = LibretroThumbnailsAgent(thumbnailSystems: [:])
        let game = MetadataFixtures.game(emulatorID: "pcsx2", title: "Devil May Cry", consoleKey: "ps2")
        let urls = agent.artworkCandidates(for: AgentQuery(game: game, matchName: "Devil May Cry (Europe) (En,Fr,De,Es,It)"))
            .map(\.url.absoluteString)
        XCTAssertEqual(urls.first, "https://raw.githubusercontent.com/libretro-thumbnails/Sony_-_PlayStation_2/master/Named_Snaps/Devil%20May%20Cry%20(Europe)%20(En,Fr,De,Es,It).png")
    }

    // MARK: - Image choice after a match

    private struct KindsAgent: ArtworkAgent {
        let id: String
        let displayName = "Kinds"
        let consoleKeys: [String]? = nil
        let kinds: [ArtworkKind]

        func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
            kinds.map { ArtworkCandidate(kind: $0, url: URL(string: "https://example.com/\(id)/\($0.rawValue)")!) }
        }
    }

    func testMatchedGamePrefersBoxartPosterFlyerTitleThenSnap() async {
        let agents: [ArtworkAgent] = [
            KindsAgent(id: "a", kinds: [.snap, .title, .flyer]),
            KindsAgent(id: "b", kinds: [.snap, .boxart, .poster]),
        ]
        let game = MetadataFixtures.game(consoleKey: "ps2")
        var request = ArtworkRequest(game: game)
        request.matchName = "SLES-50358"
        let order = await names(ArtworkAttempts(agents: agents, query: AgentQuery(game: game, matchName: request.matchName)))
        XCTAssertEqual(order, ["b:boxart", "b:poster", "a:flyer", "a:title", "a:snap", "b:snap"])
    }

    func testUnmatchedGamePrefersBoxartToo() async {
        let agents: [ArtworkAgent] = [KindsAgent(id: "a", kinds: [.snap, .boxart])]
        let game = MetadataFixtures.game()
        let order = await names(ArtworkAttempts(agents: agents, query: AgentQuery(game: game)))
        XCTAssertEqual(order, ["a:boxart", "a:snap"])
    }

    func testALaterSourceIsNotAskedWhileAnEarlierOneHasBoxArt() async {
        actor Asked { var count = 0; func note() { count += 1 } }
        struct SlowAgent: ArtworkAgent {
            let id = "slow"
            let displayName = "Slow"
            let consoleKeys: [String]? = nil
            let asked: Asked
            func artworkCandidates(for query: AgentQuery) async -> [ArtworkCandidate] {
                await asked.note()
                return []
            }
        }
        let asked = Asked()
        let agents: [ArtworkAgent] = [KindsAgent(id: "a", kinds: [.snap, .boxart]), SlowAgent(asked: asked)]
        var attempts = ArtworkAttempts(agents: agents, query: AgentQuery(game: MetadataFixtures.game())).makeAsyncIterator()
        let first = await attempts.next()
        XCTAssertEqual(first?.candidate.kind, .boxart)
        let before = await asked.count
        XCTAssertEqual(before, 0)
        let second = await attempts.next()
        XCTAssertEqual(second?.candidate.kind, .snap)
        let after = await asked.count
        XCTAssertEqual(after, 1)
    }

    private func names(_ attempts: ArtworkAttempts) async -> [String] {
        var names: [String] = []
        for await (agent, candidate) in attempts { names.append("\(agent.id):\(candidate.kind.rawValue)") }
        return names
    }
}
