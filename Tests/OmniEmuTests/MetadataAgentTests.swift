import XCTest
@testable import OmniEmu

/// Canned responses per URL; records what was asked.
final class StubHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: HTTPResponse]
    private var asked: [String] = []

    init(_ responses: [String: HTTPResponse] = [:]) {
        self.responses = responses
    }

    var requestedURLs: [String] {
        lock.withLock { asked }
    }

    func get(_ url: URL) async -> HTTPResponse {
        lock.withLock {
            asked.append(url.absoluteString)
            return responses[url.absoluteString] ?? .status(404)
        }
    }
}

enum MetadataFixtures {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 1])
    static let jpeg = Data([0xFF, 0xD8, 0xFF, 2])

    static func game(
        emulatorID: String = "mame",
        shortName: String = "pacman",
        title: String = "Pac-Man (Midway)",
        consoleKey: String = "arcade",
        serial: String? = nil,
        cloneOf: String? = nil,
        isBios: Bool = false,
        year: String? = nil,
        genre: String? = nil,
        mediaURL: URL? = nil
    ) -> GameDefinition {
        GameDefinition(
            shortName: shortName,
            title: title,
            year: year,
            publisher: nil,
            systemKey: "\(emulatorID):\(consoleKey)",
            systemTitle: "Test",
            emulatorID: emulatorID,
            mediaURL: mediaURL ?? URL(fileURLWithPath: "/roms/\(shortName).bin"),
            serial: serial,
            consoleKey: consoleKey,
            isBios: isBios,
            cloneOf: cloneOf,
            genre: genre
        )
    }
}

/// A scripted artwork agent for pipeline tests.
struct FakeArtworkAgent: ArtworkAgent {
    let id: String
    var displayName: String { id }
    var consoleKeys: [String]? = nil
    var urls: [String]

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        urls.compactMap { URL(string: $0) }.map { ArtworkCandidate(kind: .snap, url: $0) }
    }
}

final class MetadataAgentTests: XCTestCase {
    // MARK: - Queries

    func testQueryUsesTitleSetNamesAndSerialOfTheGame() {
        let query = AgentQuery(game: MetadataFixtures.game(shortName: "puckman", title: "Puck Man", cloneOf: "pacman"))
        XCTAssertEqual(query.titles, ["Puck Man"])
        XCTAssertEqual(query.setNames, ["puckman", "pacman"])
        XCTAssertNil(query.serial)
    }

    func testMatchNameThatIsASerialReplacesTheSerial() {
        let game = MetadataFixtures.game(emulatorID: "pcsx2", shortName: "game", title: "Game", consoleKey: "ps2", serial: "SLUS-11111")
        XCTAssertEqual(AgentQuery(game: game, matchName: " SLES_555.55 ").serial, "SLES-55555")
        XCTAssertEqual(AgentQuery(game: game, matchName: "SLES-55555").titles, [game.title], "a serial is no title")
        XCTAssertEqual(AgentQuery(game: game, matchName: "SLES-55555", matchedTitle: "Jak 3").titles, ["Jak 3"])
    }

    func testMatchNameThatLooksLikeASetNameReplacesTheSetNames() {
        let game = MetadataFixtures.game(shortName: "pacmanx", cloneOf: "puckman")
        XCTAssertEqual(AgentQuery(game: game, matchName: "pacman").setNames, ["pacman"])
        let titled = AgentQuery(game: game, matchName: "Pac-Man")
        XCTAssertEqual(titled.titles, ["Pac-Man"])
        XCTAssertEqual(titled.setNames, ["pacmanx", "puckman"])
    }

    // MARK: - Agents

    func testSerialCoversUseTheRepositoryOfTheConsole() {
        let agent = SerialCoverAgent()
        let ps2 = MetadataFixtures.game(emulatorID: "pcsx2", consoleKey: "ps2", serial: "SLUS-20915")
        XCTAssertTrue(agent.supports(ps2))
        XCTAssertEqual(
            agent.artworkCandidates(for: AgentQuery(game: ps2)).map(\.url.absoluteString),
            ["https://raw.githubusercontent.com/xlenore/ps2-covers/main/covers/default/SLUS-20915.jpg"]
        )
        XCTAssertFalse(agent.supports(MetadataFixtures.game()))
        let noSerial = MetadataFixtures.game(emulatorID: "duckstation", consoleKey: "psx")
        XCTAssertEqual(agent.artworkCandidates(for: AgentQuery(game: noSerial)), [])
    }

    func testGameTDBTriesTheDiscsOwnRegionFirst() {
        XCTAssertEqual(GameTDBAgent.regions(forTitleID: "BLES00246"), ["EN", "FR", "DE", "ES", "IT", "US", "JA"])
        XCTAssertEqual(GameTDBAgent.regions(forTitleID: "BCUS98128"), ["US", "EN", "JA"])
        XCTAssertEqual(GameTDBAgent.regions(forTitleID: "NPHB00123"), ["ZH", "US", "EN", "JA"])
        XCTAssertEqual(GameTDBAgent.regions(forTitleID: "BCAS20001"), ["ZH", "US", "EN", "JA"])
        let game = MetadataFixtures.game(emulatorID: "rpcs3", consoleKey: "ps3", serial: "BCUS-98128")
        XCTAssertEqual(
            GameTDBAgent(database: NoGameTDBLookup()).artworkCandidates(for: AgentQuery(game: game)).first?.url.absoluteString,
            "https://art.gametdb.com/ps3/cover/US/BCUS98128.jpg"
        )
    }

    func testGameMediaAgentReadsTheIconAndBackdropInsideADiscImage() {
        let game = MetadataFixtures.game(
            emulatorID: "rpcs3", consoleKey: "ps3", mediaURL: URL(fileURLWithPath: "/Volumes/games/Wet (USA).iso")
        )
        let candidates = GameMediaArtworkAgent().artworkCandidates(for: AgentQuery(game: game))
        XCTAssertEqual(candidates.map(\.kind), [.icon, .background])
        XCTAssertEqual(candidates.compactMap { DiscFileURL.parse($0.url)?.file }, ["PS3_GAME/ICON0.PNG", "PS3_GAME/PIC1.PNG"])
        XCTAssertEqual(candidates.compactMap { DiscFileURL.parse($0.url)?.image.path }, Array(repeating: "/Volumes/games/Wet (USA).iso", count: 2))
    }

    func testGameMediaAgentReadsDiscDumpsAndInstalledGamesFromTheirFolders() {
        let game = MetadataFixtures.game(
            emulatorID: "rpcs3", consoleKey: "ps3", mediaURL: URL(fileURLWithPath: "/games/The Shoot", isDirectory: true)
        )
        let candidates = GameMediaArtworkAgent().artworkCandidates(for: AgentQuery(game: game))
        XCTAssertEqual(candidates.map(\.url.path), [
            "/games/The Shoot/PS3_GAME/ICON0.PNG",
            "/games/The Shoot/ICON0.PNG",
            "/games/The Shoot/PS3_GAME/PIC1.PNG",
            "/games/The Shoot/PIC1.PNG",
        ])
        XCTAssertFalse(GameMediaArtworkAgent().supports(MetadataFixtures.game()))
    }

    func testArcadeDatabaseAsksForOwnSetBeforeParentPerImageKind() {
        let agent = ArcadeDatabaseAgent(http: StubHTTPClient())
        let clone = MetadataFixtures.game(shortName: "puckman", cloneOf: "pacman")
        let urls = agent.artworkCandidates(for: AgentQuery(game: clone)).map(\.url.absoluteString)
        XCTAssertEqual(Array(urls.prefix(3)), [
            "https://adb.arcadeitalia.net/media/mame/machines/puckman/ingame",
            "https://adb.arcadeitalia.net/media/mame/machines/pacman/ingame",
            "https://adb.arcadeitalia.net/media/mame/machines/puckman/title",
        ])
        XCTAssertFalse(agent.supports(MetadataFixtures.game(isBios: true)))
        XCTAssertFalse(agent.supports(MetadataFixtures.game(consoleKey: "snes")))
    }

    func testArcadeDatabaseDecodesFactsAndTrimsTheHistory() async {
        let json = """
        {"result":[{"manufacturer":"Namco (Midway license)","genre":"Maze / Collect","year":"1980","players":"2",
        "history":"Arcade Video game published 46 years ago:\\r\\n\\r\\nPac-Man (c) 1980 Midway.\\r\\n\\r\\nExport release.\\r\\n\\r\\n- TECHNICAL -\\r\\n\\r\\nUpright"}]}
        """
        let url = "https://adb.arcadeitalia.net/service_scraper.php?ajax=query_mame&game_name=pacman"
        let agent = ArcadeDatabaseAgent(http: StubHTTPClient([url: .ok(Data(json.utf8))]))

        guard case .found(let metadata) = await agent.info(for: AgentQuery(game: MetadataFixtures.game())) else {
            return XCTFail("expected metadata")
        }
        XCTAssertEqual(metadata, GameMetadata(
            year: "1980",
            publisher: "Namco (Midway license)",
            genre: "Maze / Collect",
            summary: "Pac-Man (c) 1980 Midway.\n\nExport release.",
            players: 2
        ))
    }

    func testArcadeDatabaseTreatsUnknownSetAsNotFoundAndOutageAsFailure() async {
        let url = "https://adb.arcadeitalia.net/service_scraper.php?ajax=query_mame&game_name=pacman"
        let query = AgentQuery(game: MetadataFixtures.game())
        if case .notFound = await ArcadeDatabaseAgent(http: StubHTTPClient([url: .status(400)])).info(for: query) {} else {
            XCTFail("HTTP 400 means the set is unknown")
        }
        if case .failed = await ArcadeDatabaseAgent(http: StubHTTPClient([url: .status(503)])).info(for: query) {} else {
            XCTFail("HTTP 503 must stay retryable")
        }
    }

    func testLibretroTriesSanitizedTitleAndFallsBackToSetNames() {
        let game = MetadataFixtures.game(shortName: "tomjerry", title: "Tom & Jerry: The Movie")
        let names = LibretroThumbnailsAgent.candidateNames(for: AgentQuery(game: game))
        XCTAssertEqual(names.first, "Tom & Jerry: The Movie")
        XCTAssertTrue(names.contains("Tom _ Jerry_ The Movie"))
        XCTAssertEqual(names.last, "tomjerry")

        let agent = LibretroThumbnailsAgent(thumbnailSystems: ["mame:": "MAME"])
        XCTAssertEqual(
            agent.artworkCandidates(for: AgentQuery(game: game)).first?.url.absoluteString,
            "https://raw.githubusercontent.com/libretro-thumbnails/MAME/master/Named_Snaps/Tom%20&%20Jerry%3A%20The%20Movie.png"
        )
        XCTAssertFalse(LibretroThumbnailsAgent(thumbnailSystems: [:]).supports(MetadataFixtures.game(consoleKey: "unknown")))
    }

    // MARK: - Priority, platforms and pins

    func testPriorityListsPreferredFirstThenNewAgentsAndDropsUnknownIDs() {
        XCTAssertEqual(AgentPriority.ordered(known: ["a", "b", "c"], preferred: ["c", "gone", "a", "c"]), ["c", "a", "b"])
        XCTAssertEqual(AgentPriority.ordered(known: ["a", "b"], preferred: []), ["a", "b"])
    }

    func testCatalogAppliesOrderDisabledAndPlatformExclusions() {
        let catalog = MetadataAgentCatalog.standard(thumbnailSystems: ["mame:": "MAME"], http: StubHTTPClient(), sources: .fake())
        let settings = MetadataAgentSettings(
            order: ["libretro-thumbnails", "arcade-database"],
            disabled: ["gametdb"],
            excludedPlatforms: ["libretro-thumbnails": ["arcade"]]
        )
        XCTAssertEqual(
            catalog.enabledIDs(settings),
            ["libretro-thumbnails", "arcade-database", "serial-covers", "gametdb-wii", "igdb", "launchbox", "game-media"]
        )
        XCTAssertEqual(catalog.infoAgents(settings).map(\.id), ["arcade-database", "igdb", "launchbox"])

        let arcade = MetadataFixtures.game()
        let covering = catalog.artworkAgents(settings).filter { $0.supports(arcade) }
        XCTAssertEqual(covering.map(\.id), ["arcade-database", "launchbox"], "libretro was switched off for arcade")
    }

    func testPinnedAgentIsUsedAloneOnlyWhenItCoversTheGame() {
        let agents: [ArtworkAgent] = [
            FakeArtworkAgent(id: "first", urls: []),
            FakeArtworkAgent(id: "second", urls: []),
            FakeArtworkAgent(id: "ps2only", consoleKeys: ["ps2"], urls: []),
        ]
        var request = ArtworkRequest(game: MetadataFixtures.game())
        XCTAssertEqual(ArtworkAgentSelection.agents(for: request, from: agents).map(\.id), ["first", "second"])
        request.pinnedAgentID = "second"
        XCTAssertEqual(ArtworkAgentSelection.agents(for: request, from: agents).map(\.id), ["second"])
        request.pinnedAgentID = "ps2only"
        XCTAssertEqual(ArtworkAgentSelection.agents(for: request, from: agents).map(\.id), ["first", "second"])
    }

    func testSettingsDecodeWithMissingKeys() throws {
        let decoded = try JSONDecoder().decode(MetadataAgentSettings.self, from: Data(#"{"order":["a"]}"#.utf8))
        XCTAssertEqual(decoded, MetadataAgentSettings(order: ["a"]))
    }

    // MARK: - Merging

    func testMergeTakesEachFieldFromTheHighestPriorityAgentThatHasIt() {
        let records = [
            "low": GameMetadata(year: "1999", genre: "Shooter", summary: "low"),
            "high": GameMetadata(year: "1980", summary: nil),
            "disabled": GameMetadata(publisher: "Nobody"),
        ]
        XCTAssertEqual(
            GameMetadata.merged(records: records, priority: ["high", "low"]),
            GameMetadata(year: "1980", publisher: nil, genre: "Shooter", summary: "low")
        )
    }

    func testAgentMetadataOnlyFillsWhatTheEmulatorLeftEmptyAndOverridesBeatBoth() {
        let game = MetadataFixtures.game(year: "1980")
        let filled = game.filling(from: GameMetadata(year: "1999", publisher: "Namco", genre: "Maze"))
        XCTAssertEqual(filled.year, "1980")
        XCTAssertEqual(filled.publisher, "Namco")
        XCTAssertEqual(filled.genre, "Maze")
        XCTAssertEqual(filled.applying(GameInfoOverrides(genre: "Puzzle")).genre, "Puzzle")
    }

    // MARK: - Preferences list

    func testSourceListReordersTogglesAndRoundTripsItsSettings() {
        let descriptors = MetadataAgentCatalog.standard(http: StubHTTPClient(), sources: .fake()).descriptors
        var list = MetadataSourceList(descriptors: descriptors, settings: MetadataAgentSettings())
        XCTAssertEqual(
            list.rows.map(\.descriptor.id),
            ["serial-covers", "gametdb", "gametdb-wii", "arcade-database", "igdb", "libretro-thumbnails", "launchbox", "game-media"]
        )
        XCTAssertEqual(list.rows[0].platformSummary, "PlayStation, PlayStation 2")
        XCTAssertEqual(list.rows[5].platformSummary, "All platforms")
        XCTAssertEqual(list.rows[1].descriptor.provides, ["Artwork", "Info"])
        XCTAssertEqual(list.rows[2].descriptor.provides, ["Artwork"])
        XCTAssertEqual(list.rows[3].descriptor.provides, ["Artwork", "Info"])
        XCTAssertEqual(list.rows[4].descriptor.provides, ["Info"])
        XCTAssertNil(list.rows[4].descriptor.account, "IGDB goes through the OmniEmu service")
        XCTAssertEqual(list.rows[6].descriptor.provides, ["Artwork", "Info"])
        XCTAssertNil(list.rows[6].descriptor.account, "LaunchBox is open to everyone")

        XCTAssertEqual(list.move(row: 6, by: -1), 5)
        XCTAssertNil(list.move(row: 0, by: -1))
        list.setEnabled(false, row: 1)
        list.setPlatform("psx", used: false, row: 0)

        let settings = list.settings
        XCTAssertEqual(
            settings.order,
            ["serial-covers", "gametdb", "gametdb-wii", "arcade-database", "igdb", "launchbox", "libretro-thumbnails", "game-media"]
        )
        XCTAssertEqual(settings.disabled, ["gametdb"])
        XCTAssertEqual(settings.excludedPlatforms, ["serial-covers": ["psx"]])
        XCTAssertEqual(MetadataSourceList(descriptors: descriptors, settings: settings), list)
        XCTAssertEqual(list.rows[0].platformSummary, "PlayStation 2")
    }

    func testArtworkMenuSelectsThePinnedSourceOrAutomatic() {
        let sources = [AgentDescriptor(id: "a", displayName: "A", provides: [], platforms: [])]
        XCTAssertEqual(GameInfoArtworkMenu(pinnedAgentID: "a", sources: sources).selectedIndex, 1)
        XCTAssertEqual(GameInfoArtworkMenu(pinnedAgentID: "gone", sources: sources).selectedIndex, 0)
        XCTAssertEqual(GameInfoArtworkMenu(pinnedAgentID: nil, sources: sources).options.map(\.agentID), [nil, "a"])
    }
}
