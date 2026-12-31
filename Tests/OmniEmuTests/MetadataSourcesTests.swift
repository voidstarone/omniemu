import Clocks
import XCTest
@testable import OmniEmu

/// Canned responses for requests, matched by URL without its query; records
/// every request it was sent.
final class StubRequestSender: HTTPRequestSending, @unchecked Sendable {
    private let lock = NSLock()
    private var queued: [String: [HTTPResponse]]
    private var sent: [URLRequest] = []

    init(_ responses: [String: [HTTPResponse]]) {
        queued = responses
    }

    var requests: [URLRequest] {
        lock.withLock { sent }
    }

    func send(_ request: URLRequest) async -> HTTPResponse {
        lock.withLock {
            sent.append(request)
            var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            components.query = nil
            let key = components.url!.absoluteString
            guard var list = queued[key], !list.isEmpty else { return .status(404) }
            let next = list.removeFirst()
            queued[key] = list.isEmpty ? [next] : list
            return next
        }
    }
}

final class MemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: [String: AgentCredentials]

    init(_ saved: [String: AgentCredentials] = [:]) {
        self.saved = saved
    }

    func credentials(for agentID: String) -> AgentCredentials? {
        lock.withLock { saved[agentID] }
    }

    func save(_ credentials: AgentCredentials, for agentID: String) throws {
        lock.withLock { saved[agentID] = credentials }
    }

    func remove(for agentID: String) {
        lock.withLock { saved[agentID] = nil }
    }
}

final class MetadataSourcesTests: XCTestCase {

    // MARK: - GameTDB

    func testGameTDBParserReadsEachGameAndSkipsTheGenreTree() throws {
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <datafile>
              <genres><maingenre name="theme"><subgenre name="horror"/></maingenre></genres>
              <game name="Ridge Racer 7 (USA) (EN)">
                <id>BLUS30001</id>
                <locale lang="EN"><title>Ridge Racer 7</title><synopsis>Drift.</synopsis></locale>
                <locale lang="FR"><title>Ridge Racer 7</title><synopsis>Dérapage.</synopsis></locale>
                <developer>Namco Bandai Games</developer>
                <publisher>Namco Bandai Games</publisher>
                <date year="2006" month="11" day="13"/>
                <genre>racing,arcade</genre>
                <input players="2"><control type="pad" required="true"/></input>
              </game>
              <game name="Empty"><id>BLUS99999</id><genre></genre></game>
            </datafile>
            """
        let entries = try GameTDBXMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(entries.count, 1, "a game with no facts is left out")
        XCTAssertEqual(entries["BLUS30001"], GameMetadata(
            year: "2006", publisher: "Namco Bandai Games", genre: "Racing, Arcade", summary: "Drift.", players: 2
        ))
    }

    func testGameTDBAgentLooksUpByDashlessTitleID() async {
        struct Lookup: GameTDBLookup {
            func metadata(titleID: String) async -> AgentLookup<GameMetadata> {
                titleID == "BLUS30001" ? .found(GameMetadata(genre: "Racing")) : .notFound
            }
        }
        let agent = GameTDBAgent(database: Lookup())
        let game = MetadataFixtures.game(emulatorID: "rpcs3", shortName: "rr7", consoleKey: "ps3", serial: "BLUS-30001")
        guard case .found(let metadata) = await agent.info(for: AgentQuery(game: game)) else {
            return XCTFail("expected a match")
        }
        XCTAssertEqual(metadata.genre, "Racing")
        XCTAssertEqual(agent.descriptor.provides, ["Artwork", "Info"])
    }

    // MARK: - LaunchBox

    func testLaunchBoxParserIndexesKnownPlatformsUnderNamesAndAlternateNames() throws {
        let xml = """
            <?xml version="1.0" standalone="yes"?>
            <LaunchBox>
              <Game>
                <Name>Time Crisis II</Name>
                <ReleaseDate>2001-10-01</ReleaseDate>
                <Overview>Light gun shooter.</Overview>
                <MaxPlayers>2</MaxPlayers>
                <DatabaseID>11</DatabaseID>
                <Platform>Sony Playstation 2</Platform>
                <Genres>Action; Shooter</Genres>
                <Publisher>Namco Hometek</Publisher>
              </Game>
              <Game>
                <Name>Zaxxon</Name>
                <ReleaseYear>2001</ReleaseYear>
                <DatabaseID>1</DatabaseID>
                <Platform>Coleco ADAM</Platform>
                <Genres>Shooter</Genres>
              </Game>
              <Platform><Name>Sony Playstation 2</Name></Platform>
              <GameAlternateName>
                <AlternateName>Time Crisis 2</AlternateName>
                <DatabaseID>11</DatabaseID>
              </GameAlternateName>
              <GameImage><DatabaseID>11</DatabaseID><FileName>jp-back.jpg</FileName><Type>Box - Back</Type><Region>Japan</Region></GameImage>
              <GameImage><DatabaseID>11</DatabaseID><FileName>us-back.jpg</FileName><Type>Box - Back</Type><Region>North America</Region></GameImage>
              <GameImage><DatabaseID>11</DatabaseID><FileName>us-front.jpg</FileName><Type>Box - Front</Type><Region>North America</Region></GameImage>
              <GameImage><DatabaseID>11</DatabaseID><FileName>us-spine.jpg</FileName><Type>Box - Spine</Type><Region>North America</Region></GameImage>
              <GameImage><DatabaseID>1</DatabaseID><FileName>zaxxon.jpg</FileName><Type>Box - Back</Type></GameImage>
            </LaunchBox>
            """
        let entries = try LaunchBoxXMLParser.parse(data: Data(xml.utf8))
        let expected = GameMetadata(
            year: "2001", publisher: "Namco Hometek", genre: "Action, Shooter", summary: "Light gun shooter.", players: 2
        )
        XCTAssertEqual(entries[consoleKey: "ps2", title: "Time Crisis II (USA)"]?.metadata, expected)
        XCTAssertEqual(entries[consoleKey: "ps2", title: "Time Crisis 2"]?.metadata, expected)
        XCTAssertEqual(
            entries[consoleKey: "ps2", title: "Time Crisis 2"]?.boxes,
            [
                BoxScanFiles(region: "Japan", back: "jp-back.jpg"),
                BoxScanFiles(region: "North America", front: "us-front.jpg", back: "us-back.jpg", spine: "us-spine.jpg"),
            ],
            "by release"
        )
        XCTAssertEqual(
            entries[consoleKey: "ps2", title: "Time Crisis 2"]?.pictures,
            [
                LaunchBoxPicture(kind: .boxBack, region: "Japan", file: "jp-back.jpg"),
                LaunchBoxPicture(kind: .boxBack, region: "North America", file: "us-back.jpg"),
                LaunchBoxPicture(kind: .boxart, region: "North America", file: "us-front.jpg"),
                LaunchBoxPicture(kind: .boxSpine, region: "North America", file: "us-spine.jpg"),
            ]
        )
        XCTAssertEqual(entries.count, 1, "the ADAM is not a platform OmniEmu covers; II and 2 share a key")
        XCTAssertEqual(GameGenre.bucket(for: expected.genre), "Shooter")
    }

    func testLaunchBoxAgentAsksWithTheGamesConsoleAndTitles() async {
        final class Recorder: LaunchBoxLookup, @unchecked Sendable {
            var asked: (String, [String])?
            func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata> {
                asked = (consoleKey, titles)
                return .notFound
            }
            func pictures(consoleKey: String, titles: [String]) async -> AgentLookup<[LaunchBoxPicture]> {
                .found([
                    LaunchBoxPicture(kind: .boxart, region: "Japan", file: "jp.jpg"),
                    LaunchBoxPicture(kind: .boxart, region: "", file: "../odd.jpg"),
                    LaunchBoxPicture(kind: .boxart, region: "North America", file: "us.png"),
                ])
            }
        }
        let recorder = Recorder()
        let agent = LaunchBoxAgent(database: recorder)
        let game = MetadataFixtures.game(emulatorID: "pcsx2", shortName: "tc2", title: "Time Crisis II (USA)", consoleKey: "ps2")
        _ = await agent.info(for: AgentQuery(game: game))
        XCTAssertEqual(recorder.asked?.0, "ps2")
        XCTAssertEqual(recorder.asked?.1, ["Time Crisis II (USA)"])
        XCTAssertFalse(agent.supports(MetadataFixtures.game(consoleKey: "adam")))

        let candidates = await agent.artworkCandidates(for: AgentQuery(game: game))
        XCTAssertEqual(
            candidates.map(\.url.absoluteString),
            ["https://images.launchbox-app.com/us.png", "https://images.launchbox-app.com/jp.jpg"],
            "the game's own market first, and no odd file names"
        )
        let elsewhere = await agent.artworkCandidates(for: AgentQuery(game: MetadataFixtures.game(consoleKey: "adam")))
        XCTAssertEqual(elsewhere, [])
    }

    func testLaunchBoxKeepsAFewPicturesOfEachUsefulKind() {
        var selection = LaunchBoxPictureSelection()
        selection.add(type: "Box - Front", region: "Japan", file: "jp.jpg")
        selection.add(type: "Box - Front", region: "Japan", file: "jp-again.jpg")
        selection.add(type: "Box - Front", region: "Europe", file: "eu.jpg")
        selection.add(type: "Clear Logo", region: "", file: "logo.png")
        for number in 1...6 { selection.add(type: "Screenshot - Gameplay", region: "", file: "\(number).png") }
        XCTAssertEqual(selection.pictures.map(\.file), ["jp.jpg", "eu.jpg", "1.png", "2.png", "3.png", "4.png"])
    }

    func testLaunchBoxIndexRoundTripsAndReadsTheOlderForm() throws {
        let entry = LaunchBoxEntry(
            metadata: GameMetadata(year: "2001"), pictures: [LaunchBoxPicture(kind: .snap, region: "", file: "a.png")]
        )
        let key = LaunchBoxIndex.key(consoleKey: "ps2", title: "Time Crisis II")
        let index = LaunchBoxIndex(names: [key: "11"], entries: ["11": entry])
        let read = try JSONDecoder().decode(LaunchBoxIndex.self, from: JSONEncoder().encode(index))
        XCTAssertEqual(read[consoleKey: "ps2", title: "Time Crisis 2"], entry)
        let older = try JSONDecoder().decode(LaunchBoxIndex.self, from: JSONEncoder().encode([key: entry]))
        XCTAssertEqual(older[consoleKey: "ps2", title: "Time Crisis 2"], entry)
    }

    // MARK: - IGDB

    func testIGDBMetadataTakesPublisherGenresYearAndPlayers() throws {
        let json = """
            [{"name":"Time Crisis II","first_release_date":1003000000,"summary":" Shoot. ",
              "genres":[{"name":"Shooter"},{"name":"Arcade"}],
              "involved_companies":[{"company":{"name":"Namco"},"publisher":false},{"company":{"name":"Namco Hometek"},"publisher":true}],
              "multiplayer_modes":[{"offlinemax":2,"offlinecoopmax":2}]}]
            """
        let games = try JSONDecoder().decode([IGDBResponse.Game].self, from: Data(json.utf8))
        XCTAssertEqual(IGDBResponse.metadata(from: games[0]), GameMetadata(
            year: "2001", publisher: "Namco Hometek", genre: "Shooter, Arcade", summary: "Shoot.", players: 2
        ))
    }

    func testIGDBBestMatchPrefersExactNamesAndRejectsUnrelatedResults() {
        func game(_ name: String) -> IGDBResponse.Game {
            try! JSONDecoder().decode(IGDBResponse.Game.self, from: Data(#"{"name":"\#(name)","summary":"\#(name)"}"#.utf8))
        }
        let results = [game("Time Crisis II: Special"), game("Time Crisis II")]
        let key = MetadataTitleKey.make("Time Crisis 2 (USA)")
        XCTAssertEqual(IGDBResponse.bestMatch(results, for: key)?.summary, "Time Crisis II")
        XCTAssertEqual(IGDBResponse.bestMatch([game("Time Crisis II: Special")], for: key)?.summary, "Time Crisis II: Special")
        XCTAssertNil(IGDBResponse.bestMatch([game("Point Blank")], for: key))
    }

    private static let service = OmniEmuService(baseURL: URL(string: "https://omniemu.voidstar.one/api/igdb")!, appKey: "k3y")
    private static let searchURL = "https://omniemu.voidstar.one/api/igdb/v1/games/search"

    func testOmniEmuServiceComesFromInfoPlistAndNeedsHTTPS() {
        XCTAssertEqual(
            OmniEmuService.from(infoDictionary: ["OmniEmuServiceURL": "https://omniemu.voidstar.one/api/igdb", "OmniEmuServiceKey": "k"]),
            OmniEmuService(baseURL: URL(string: "https://omniemu.voidstar.one/api/igdb")!, appKey: "k")
        )
        XCTAssertNil(OmniEmuService.from(infoDictionary: ["OmniEmuServiceURL": "http://omniemu.voidstar.one/api/igdb"]))
        XCTAssertNil(OmniEmuService.from(infoDictionary: [:]))
        XCTAssertNotNil(OmniEmuService.fromBundle(Bundle(for: AppDelegate.self)), "the app's Info.plist names the service")
    }

    func testIGDBProxySearchPostsTitleAndPlatformWithTheAppKey() async throws {
        let body = Data(#"[{"name":"Time Crisis II","genres":[{"name":"Shooter"}]}]"#.utf8)
        let http = StubRequestSender([Self.searchURL: [.ok(body)]])
        let client = IGDBProxyClient(service: Self.service, http: http, minimumInterval: .zero)

        let result = await client.game(titles: ["Time Crisis 2 (USA)"], platformID: 8)
        guard case .found(let metadata) = result else { return XCTFail("expected a match, got \(result)") }
        XCTAssertEqual(metadata.genre, "Shooter")

        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(request.url?.absoluteString, Self.searchURL)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-OmniEmu-Key"), "k3y")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let sent = try JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any]
        XCTAssertEqual(sent?["title"] as? String, "time crisis 2")
        XCTAssertEqual(sent?["platformID"] as? Int, 8)
    }

    func testIGDBProxyWaitsOutARateLimitOnceAndMapsErrors() async {
        final class Waits: @unchecked Sendable { var count = 0 }
        let waits = Waits()
        let limited = StubRequestSender([Self.searchURL: [.status(429), .ok(Data("[]".utf8))]])
        let client = IGDBProxyClient(service: Self.service, http: limited, minimumInterval: .zero, wait: { _ in waits.count += 1 })
        let afterWait = await client.game(titles: ["Nothing"], platformID: 8)
        guard case .notFound = afterWait else { return XCTFail("expected notFound, got \(afterWait)") }
        XCTAssertEqual(waits.count, 1)
        XCTAssertEqual(limited.requests.count, 2)

        let down = IGDBProxyClient(service: Self.service, http: StubRequestSender([Self.searchURL: [.status(502)]]), minimumInterval: .zero)
        let failed = await down.game(titles: ["Anything"], platformID: 8)
        guard case .failed(let message) = failed else { return XCTFail("expected failed, got \(failed)") }
        XCTAssertEqual(message, "the IGDB service answered HTTP 502")
    }

    func testIGDBAgentIsSkippedWithoutAServiceAndNeedsNoSignIn() {
        let ps2 = MetadataFixtures.game(emulatorID: "pcsx2", consoleKey: "ps2")
        let configured = IGDBAgent(client: IGDBProxyClient(service: Self.service, http: StubRequestSender([:])))
        XCTAssertTrue(configured.supports(ps2))
        XCTAssertFalse(IGDBAgent(client: NoIGDBClient()).supports(ps2))
        XCTAssertNil(configured.descriptor.account)
        XCTAssertTrue(MetadataAgentCatalog.standard(http: OfflineNetwork(), sources: .fake()).accountAgents.isEmpty)
    }

    // MARK: - Accounts

    /// A source behind a sign-in, accepting one password.
    private struct FakeAccountAgent: InfoAgent, AccountAgent {
        let id = "fake"
        let displayName = "Fake"
        let consoleKeys: [String]? = nil
        let account = AgentAccountRequirement(
            fields: [
                AgentAccountField(id: "user", label: "User", isSecret: false),
                AgentAccountField(id: "password", label: "Password", isSecret: true),
            ],
            instructions: "",
            signUpURL: nil
        )

        func verify(_ credentials: AgentCredentials) async -> AgentSignInResult {
            credentials["password"] == "right" ? .signedIn : .rejected("Wrong password.")
        }

        func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> { .notFound }
    }

    @MainActor
    func testSignInKeepsCredentialsOnlyWhenTheServiceAcceptsThem() async {
        let store = MemoryCredentialStore()
        let accounts = MetadataAccountsImpl(agents: [FakeAccountAgent()], store: store)
        var notified = 0
        accounts.addObserver { notified += 1 }

        let missing = await accounts.signIn(agentID: "fake", credentials: ["user": "me", "password": " "])
        XCTAssertEqual(missing, .rejected("Enter the Password."))
        let refused = await accounts.signIn(agentID: "fake", credentials: ["user": "me", "password": "wrong"])
        XCTAssertEqual(refused, .rejected("Wrong password."))
        XCTAssertFalse(accounts.isSignedIn(agentID: "fake"))
        XCTAssertEqual(notified, 0)
    }

    @MainActor
    func testSignInStoresTrimmedValuesShowsOnlyTheVisibleOnesAndSignOutForgets() async {
        let store = MemoryCredentialStore()
        let accounts = MetadataAccountsImpl(agents: [FakeAccountAgent()], store: store)
        var notified = 0
        accounts.addObserver { notified += 1 }

        let result = await accounts.signIn(agentID: "fake", credentials: ["user": " me ", "password": "right\n"])
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(store.credentials(for: "fake"), ["user": "me", "password": "right"])
        XCTAssertEqual(accounts.visibleCredentials(agentID: "fake"), ["user": "me"], "the secret is never handed back")

        accounts.signOut(agentID: "fake")
        XCTAssertFalse(accounts.isSignedIn(agentID: "fake"))
        XCTAssertEqual(notified, 2)
    }

    func testAccountPresentation() {
        let fields = [AgentAccountField(id: "a", label: "A", isSecret: false), AgentAccountField(id: "b", label: "B", isSecret: true)]
        XCTAssertFalse(MetadataAccountPresentation.canSignIn(fields: fields, values: ["a": "x", "b": "  "]))
        XCTAssertTrue(MetadataAccountPresentation.canSignIn(fields: fields, values: ["a": "x", "b": "y"]))
        let descriptor = FakeAccountAgent().descriptor
        XCTAssertEqual(MetadataAccountPresentation.sourceTitle(descriptor, signedIn: false), "Fake (sign-in needed)")
        XCTAssertEqual(MetadataAccountPresentation.sourceTitle(descriptor, signedIn: true), "Fake")
        XCTAssertEqual(MetadataAccountPresentation.sourceTitle(IGDBAgent(client: NoIGDBClient()).descriptor, signedIn: false), "IGDB")
    }

    // MARK: - Downloaded index cache

    /// An index reduced to other platforms than the app now covers is
    /// rebuilt early, but still answers when that fails.
    func testIndexBuiltForAnotherCoverageIsStale() async {
        let fs = FakeFS()
        func makeIndex(coverage: String?, build: @escaping @Sendable () throws -> [String: Int]) -> DownloadedIndex<[String: Int]> {
            DownloadedIndex(
                label: "test", cacheFile: URL(fileURLWithPath: "/fake/cache/coverage.json"),
                maxAge: 1000, coverage: coverage, fs: fs, clock: DateClockImpl(), build: { try build() }
            )
        }
        @Sendable func offline() throws -> [String: Int] { throw DownloadedIndexError.parse("offline") }

        let old = await makeIndex(coverage: nil) { ["ps2": 1] }.index()
        XCTAssertEqual(old, ["ps2": 1])
        let failed = await makeIndex(coverage: "ps2,wii") { try offline() }.index()
        XCTAssertEqual(failed, ["ps2": 1], "the old copy still answers")
        let rebuilt = await makeIndex(coverage: "ps2,wii") { ["ps2": 1, "wii": 2] }.index()
        XCTAssertEqual(rebuilt, ["ps2": 1, "wii": 2])
        let kept = await makeIndex(coverage: "ps2,wii") { try offline() }.index()
        XCTAssertEqual(kept, ["ps2": 1, "wii": 2])
    }

    func testDownloadedIndexBuildsOnceKeepsAStaleCopyAndWaitsBeforeRetrying() async {
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_000_000) }
        final class Builder: @unchecked Sendable {
            var calls = 0
            var fails = false
        }
        let clock = Clock()
        let builder = Builder()
        let fs = StrictMemoryFS()
        let file = URL(fileURLWithPath: "/cache/index.json")
        func makeIndex() -> DownloadedIndex<[String: Int]> {
            DownloadedIndex(label: "test", cacheFile: file, maxAge: 100, retryDelay: 50, fs: fs, clock: StubDateClock { clock.now }) {
                builder.calls += 1
                if builder.fails { throw DownloadedIndexError.download("offline") }
                return ["v": builder.calls]
            }
        }

        let index = makeIndex()
        let first = await index.index()
        let cached = await index.index()
        XCTAssertEqual(first, ["v": 1])
        XCTAssertEqual(cached, ["v": 1])
        XCTAssertEqual(builder.calls, 1)

        // A new launch reads the disk copy rather than downloading again.
        let relaunched = await makeIndex().index()
        XCTAssertEqual(relaunched, ["v": 1])
        XCTAssertEqual(builder.calls, 1)

        // Stale and offline: the old copy answers, and the next lookup
        // inside the retry delay does not try again.
        clock.now += 150
        builder.fails = true
        let stale = await index.index()
        let soon = await index.index()
        XCTAssertEqual(stale, ["v": 1])
        XCTAssertEqual(soon, ["v": 1])
        XCTAssertEqual(builder.calls, 2)

        clock.now += 60
        builder.fails = false
        let rebuilt = await index.index()
        XCTAssertEqual(rebuilt, ["v": 3])
    }

    // MARK: - DuckStation gamedb.yaml

    func testDuckStationYamlFactsGiveGenrePublisherAndYearAndSkipDemoGenres() {
        let yaml = """
            SLUS-00067:
              name: "Castlevania - Symphony of the Night"
              saveName: "Castlevania - Symphony of the Night (USA)"
              metadata:
                publisher: "Konami"
                releaseDate: "1997-10-15"
                genre: "Platformer / Action"
                minPlayers: 1
                maxPlayers: 2
            SLUS-90001:
              name: "Demo Disc"
              metadata:
                genre: "** DEMO **"
            """
        let facts = DuckStationGameDB.parseFacts(from: yaml)
        XCTAssertEqual(facts["SLUS-00067"], DuckStationDiscFacts(genre: "Platformer / Action", publisher: "Konami", year: "1997", players: 2))
        XCTAssertNil(facts["SLUS-90001"])
        XCTAssertEqual(GameGenre.bucket(for: "Platformer / Action"), "Platform")
    }

    @MainActor
    func testDuckStationGenreComesFromTheYamlWhenThereIsNoGamesDB() throws {
        let folder = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try RealDisk.files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? RealDisk.files.removeItem(at: folder) }
        let yaml = folder.appendingPathComponent("gamedb.yaml")
        try """
            SLUS-00067:
              saveName: "Castlevania - Symphony of the Night (USA)"
              metadata:
                genre: "Platformer / Action"
            """.write(to: yaml, atomically: true, encoding: .utf8)
        let db = DuckStationGameDB(candidates: [folder.appendingPathComponent("games.db"), yaml], files: RealDisk.files)
        XCTAssertEqual(db.genre(serial: "slus-00067", title: nil), "Platformer / Action")
        XCTAssertNil(db.genre(serial: "SLUS-99999", title: nil))
    }

    func testTitleKeysTreatRomanSequelNumbersAsDigits() {
        XCTAssertEqual(MetadataTitleKey.make("Time Crisis II"), MetadataTitleKey.make("Time Crisis 2 (USA)"))
        XCTAssertEqual(MetadataTitleKey.make("Final Fantasy VII"), "final fantasy 7")
        XCTAssertEqual(MetadataTitleKey.make("Lethal Enforcers I & II"), "lethal enforcers i 2")
    }

    // MARK: - Genre buckets

    func testGenreBucketsUnderstandTheNewSourcesWording() {
        XCTAssertEqual(GameGenre.bucket(for: "Action, First-Person Shooter"), "Shooter")
        XCTAssertEqual(GameGenre.bucket(for: "Action, Action Rpg"), "RPG")
        XCTAssertEqual(GameGenre.bucket(for: "Action, 3D Platformer"), "Platform")
        XCTAssertEqual(GameGenre.bucket(for: "Action; Platform"), "Platform")
        XCTAssertEqual(GameGenre.bucket(for: "Real Time Strategy (RTS)"), "Strategy")
        XCTAssertEqual(GameGenre.bucket(for: "Role-playing (RPG), Adventure"), "Adventure")
        XCTAssertEqual(GameGenre.bucket(for: "Card & Board Game"), "Board")
        XCTAssertEqual(GameGenre.bucket(for: "Hack and slash/Beat 'em up"), "Beat 'em Up")
        XCTAssertEqual(GameGenre.bucket(for: "Horror"), "Horror")
        XCTAssertEqual(GameGenre.bucket(for: "Action, Survival Horror"), "Horror")
        XCTAssertEqual(GameGenre.bucket(for: "Action, Adventure, Horror"), "Horror")
        XCTAssertEqual(GameGenre.bucket(for: "Horror, Shooter"), "Shooter")
        // MAME categories keep their buckets.
        XCTAssertEqual(GameGenre.bucket(for: "Platform / Shooter Scrolling"), "Platform")
        XCTAssertEqual(GameGenre.bucket(for: "Driving / Race (chase view)"), "Racing")
        XCTAssertEqual(GameGenre.bucket(for: "Handheld / Plug n' Play TV Game / Action"), "Action")
    }

    // MARK: - Preferences window

    func testPreferencesWindowShrinksToTheVisibleScreenAndStaysOnIt() {
        let visible = NSRect(x: 0, y: 40, width: 1728, height: 1037)
        let minimum = NSSize(width: 860, height: 480)
        let tall = PreferencesModel.frame(NSRect(x: 374, y: -100, width: 980, height: 1191), fittingIn: visible, minimum: minimum)
        XCTAssertEqual(tall, NSRect(x: 374, y: 40, width: 980, height: 1037))

        let offRight = PreferencesModel.frame(NSRect(x: 1500, y: 200, width: 980, height: 660), fittingIn: visible, minimum: minimum)
        XCTAssertEqual(offRight, NSRect(x: 748, y: 200, width: 980, height: 660))

        let fits = NSRect(x: 100, y: 100, width: 980, height: 660)
        XCTAssertEqual(PreferencesModel.frame(fits, fittingIn: visible, minimum: minimum), fits)

        let tinyScreen = NSRect(x: 0, y: 0, width: 800, height: 400)
        XCTAssertEqual(PreferencesModel.frame(fits, fittingIn: tinyScreen, minimum: minimum).size, NSSize(width: 800, height: 400))
    }
}
