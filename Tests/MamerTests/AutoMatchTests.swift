import XCTest
@testable import mamer

final class AutoMatchTests: XCTestCase {
    private func candidate(
        _ title: String,
        source: String,
        matchName: String? = nil,
        detail: String = "",
        evidence: MatchEvidence = .title
    ) -> MatchCandidate {
        MatchCandidate(title: title, detail: detail, sourceName: source, matchName: matchName ?? title, agentID: "agent-\(source)", evidence: evidence)
    }

    private func dosGame(_ name: String) -> GameDefinition {
        MetadataFixtures.game(emulatorID: BackendID.dosboxStaging, shortName: name, title: DOSBoxStagingProvider.title(for: name), consoleKey: "dos")
    }

    private func found(_ source: String, _ candidates: [MatchCandidate]) -> MatchSearchBatch {
        MatchSearchBatch(sourceName: source, outcome: .found(candidates))
    }

    private struct FixedSource: MatchSearchSource {
        let displayName: String
        let outcome: MatchSearchOutcome
        func supports(_ game: GameDefinition) -> Bool { true }
        func search(_ text: String, for game: GameDefinition) async -> MatchSearchOutcome { outcome }
    }

    /// Answers from a table of match names; anything else has no image.
    private final class StubChecker: MatchImageChecking, @unchecked Sendable {
        private let lock = NSLock()
        private let answers: [String: MatchImageCheck]
        private var asked: [String] = []

        init(_ answers: [String: MatchImageCheck] = [:]) {
            self.answers = answers
        }

        var checked: [String] {
            lock.withLock { asked }
        }

        func check(_ candidate: MatchCandidate, for game: GameDefinition) async -> MatchImageCheck {
            lock.withLock { asked.append(candidate.matchName) }
            return answers[candidate.matchName] ?? .missing
        }
    }

    private struct AlwaysFound: MatchImageChecking {
        func check(_ candidate: MatchCandidate, for game: GameDefinition) async -> MatchImageCheck { .found }
    }

    // MARK: - Policy

    func testExactTitleIgnoringTagsAndNumeralSpellingComesFirst() {
        let batches = [found("libretro", [
            candidate("Time Crisis 2 Special", source: "libretro"),
            candidate("Time Crisis II (USA)", source: "libretro"),
        ])]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Time Crisis 2", game: MetadataFixtures.game(), sourceOrder: ["libretro"])
        XCTAssertEqual(guesses.first?.title, "Time Crisis II (USA)")
    }

    func testAnotherNumberIsNeverAGuess() {
        let batches = [found("libretro", [candidate("Time Crisis 3 (USA)", source: "libretro")])]
        XCTAssertEqual(AutoMatchPolicy.guesses(batches, query: "Time Crisis", game: MetadataFixtures.game(), sourceOrder: []), [])
    }

    func testCloseTitleIsAGuessButAFarOneIsNot() {
        let batches = [found("PCSX2", [
            candidate("ICO & Shadow of the Colossus", source: "PCSX2"),
            candidate("Shadow of the Colossus Ico Collection Bonus Disc", source: "PCSX2"),
        ])]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Shadow of the Colossus Ico", game: MetadataFixtures.game(), sourceOrder: [])
        XCTAssertEqual(guesses.map(\.title), ["ICO & Shadow of the Colossus"])
    }

    func testTypoInTheGamesTitleStillGuesses() {
        let batches = [found("libretro", [
            candidate("Shadow of the Colossus (USA)", source: "libretro"),
            candidate("Shadow of the Colossus 2", source: "libretro"),
        ])]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Shadow of the Colosus", game: MetadataFixtures.game(), sourceOrder: [])
        XCTAssertEqual(guesses.map(\.title), ["Shadow of the Colossus (USA)"])
    }

    func testBundleNameWithoutItsPlusIsAnExactGuess() {
        let batches = [found("libretro", [candidate("Shadow of the Colossus + Ico (Europe) (En,Fr,De,Es,It)", source: "libretro")])]
        let game = MetadataFixtures.game(emulatorID: "pcsx2", shortName: "Shadow of the Colossus Ico (Europe) (EnFrDeEsIt)", title: "Shadow of the Colossus Ico", consoleKey: "ps2")
        let guesses = AutoMatchPolicy.guesses(batches, query: "Shadow of the Colossus Ico", game: game, sourceOrder: [])
        XCTAssertEqual(guesses.count, 1)
    }

    func testExactTitleBeatsCloseOneFromAnEarlierSource() {
        let batches = [
            found("PCSX2", [candidate("Metal Gear Solid Integral", source: "PCSX2")]),
            found("libretro", [candidate("Metal Gear Solid (USA)", source: "libretro")]),
        ]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Metal Gear Solid", game: MetadataFixtures.game(), sourceOrder: ["PCSX2", "libretro"])
        XCTAssertEqual(guesses.map(\.title), ["Metal Gear Solid (USA)", "Metal Gear Solid Integral"])
    }

    func testEarlierSourceWinsWhateverOrderAnswersArrive() {
        let batches = [
            found("libretro", [candidate("God Hand (USA)", source: "libretro")]),
            found("PCSX2", [candidate("God Hand", source: "PCSX2", matchName: "SLUS-21503")]),
        ]
        let guesses = AutoMatchPolicy.guesses(batches, query: "God Hand", game: MetadataFixtures.game(), sourceOrder: ["PCSX2", "libretro"])
        XCTAssertEqual(guesses.first?.matchName, "SLUS-21503")
    }

    func testGamesOwnRegionAndDiscWinAndDemosAreSkipped() {
        let game = MetadataFixtures.game(emulatorID: "duckstation", shortName: "Metal Gear Solid (USA) (Disc 1)", title: "Metal Gear Solid", consoleKey: "psx")
        let batches = [found("libretro", [
            candidate("Metal Gear Solid (Asia) (Demo)", source: "libretro"),
            candidate("Metal Gear Solid (USA) (Disc 1) (Cingular Wireless Demo)", source: "libretro"),
            candidate("Metal Gear Solid (Europe)", source: "libretro"),
            candidate("Metal Gear Solid (USA) (Disc 2)", source: "libretro"),
            candidate("Metal Gear Solid (USA) (Disc 1)", source: "libretro"),
        ])]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Metal Gear Solid", game: game, sourceOrder: ["libretro"])
        XCTAssertEqual(guesses.map(\.title), [
            "Metal Gear Solid (USA) (Disc 1)", "Metal Gear Solid (USA) (Disc 2)", "Metal Gear Solid (Europe)",
        ])
    }

    func testGamesOwnSerialWinsAmongSameTitles() {
        let game = MetadataFixtures.game(emulatorID: "rpcs3", shortName: "Beyond Good & Evil HD [NPUB30394]", title: "Beyond Good & Evil HD", consoleKey: "ps3", serial: "NPUB-30394")
        let batches = [found("GameTDB", [
            candidate("Beyond Good and Evil HD", source: "GameTDB", matchName: "NPEB-00435", detail: "NPEB-00435 · Europe"),
            candidate("Beyond Good & Evil HD", source: "GameTDB", matchName: "NPUB-30394", detail: "NPUB-30394 · USA"),
        ])]
        let guesses = AutoMatchPolicy.guesses(batches, query: "Beyond Good & Evil HD", game: game, sourceOrder: [])
        XCTAssertEqual(guesses.map(\.matchName), ["NPUB-30394", "NPEB-00435"])
    }

    // MARK: - Evidence beyond the title

    func testAnEntryTheFilesSingleOutIsAGuessWhateverItsTitle() {
        let game = dosGame("indyjones")
        let batches = [
            found("DOS game catalogs", [candidate("Indiana Jones and the Fate of Atlantis", source: "DOS game catalogs", evidence: .gameFiles)]),
            found("libretro", []),
        ]
        let guesses = AutoMatchPolicy.guesses(batches, query: game.title, game: game, sourceOrder: ["DOS game catalogs", "libretro"])
        XCTAssertEqual(guesses.map(\.title), ["Indiana Jones and the Fate of Atlantis"])
    }

    func testASoleResultOnItsTitleAloneIsNoGuess() {
        // Each source's only answer, and the wrong game both times.
        let carmageddon = dosGame("DOSBOX_CARMDEMO")
        let car = [
            found("DOS game catalogs", [candidate("Car", source: "DOS game catalogs")]),
            found("libretro", [candidate("Car", source: "libretro")]),
        ]
        XCTAssertEqual(AutoMatchPolicy.guesses(car, query: carmageddon.title, game: carmageddon, sourceOrder: []), [])

        // A title search lists what is merely alike: on any platform the
        // only hit may be another game in the series.
        let titan = [found("PCSX2", [candidate("Time Crisis", source: "PCSX2", matchName: "SLUS-20219")])]
        XCTAssertEqual(AutoMatchPolicy.guesses(titan, query: "Time Crisis Project Titan", game: MetadataFixtures.game(), sourceOrder: []), [])
    }

    func testAFileCandidateOfferedOnItsTitleIsJudgedByItsTitle() {
        let game = dosGame("DOSBOX_ALONEDARK")
        let batches = [found("DOS game catalogs", [
            candidate("Pop-Up", source: "DOS game catalogs", detail: "Matches this game's files"),
            candidate("Alone", source: "DOS game catalogs"),
        ])]
        XCTAssertEqual(AutoMatchPolicy.guesses(batches, query: game.title, game: game, sourceOrder: []), [])
    }

    func testTheFilesComeBeforeExactAndCloseTitles() {
        let wolf = dosGame("DOSBOX_WOLF3D")
        let wolfBatches = [
            found("libretro", [candidate("Wolf", source: "libretro")]),
            found("DOS game catalogs", [
                candidate("Wolfenstein 3D", source: "DOS game catalogs", evidence: .gameFiles),
                candidate("Wolf", source: "DOS game catalogs"),
            ]),
        ]
        let wolfGuesses = AutoMatchPolicy.guesses(wolfBatches, query: wolf.title, game: wolf, sourceOrder: ["DOS game catalogs", "libretro"])
        XCTAssertEqual(wolfGuesses.map(\.title), ["Wolfenstein 3D"])

        let doom = MetadataFixtures.game(emulatorID: BackendID.dosboxStaging, shortName: "doom", title: "Doom", consoleKey: "dos")
        let doomBatches = [
            found("libretro", [candidate("Doom", source: "libretro"), candidate("DOOM (1993)", source: "libretro")]),
            found("DOS game catalogs", [candidate("DOOM", source: "DOS game catalogs", evidence: .gameFiles)]),
        ]
        let doomGuesses = AutoMatchPolicy.guesses(doomBatches, query: "Doom", game: doom, sourceOrder: ["libretro", "DOS game catalogs"])
        XCTAssertEqual(doomGuesses.map(\.sourceName), ["DOS game catalogs", "libretro", "libretro"], "unchanged after the files' entry")
        XCTAssertEqual(doomGuesses.dropFirst().map(\.title), ["Doom", "DOOM (1993)"])
    }

    func testTheFilesNeverMakeADemoAGuessForAFullGame() {
        let game = dosGame("lemmings")
        let batches = [found("DOS game catalogs", [candidate("Lemmings (Demo)", source: "DOS game catalogs", evidence: .gameFiles)])]
        XCTAssertEqual(AutoMatchPolicy.guesses(batches, query: game.title, game: game, sourceOrder: []), [])
    }

    func testOneWordThatStartsAnotherIsNotCloseButATypoIs() {
        for (query, title) in [("Shadow", "Shadowgate"), ("Wolf3d", "Wolf"), ("Alientrilogy", "Alien"), ("Okami", "Okamiden")] {
            let batches = [found("libretro", [candidate(title, source: "libretro")])]
            XCTAssertEqual(AutoMatchPolicy.guesses(batches, query: query, game: MetadataFixtures.game(), sourceOrder: []), [], "\(query) / \(title)")
        }
        let typo = [found("libretro", [candidate("Colossus (USA)", source: "libretro")])]
        XCTAssertEqual(AutoMatchPolicy.guesses(typo, query: "Colosus", game: MetadataFixtures.game(), sourceOrder: []).count, 1)
    }

    func testTagsFoldRegionSpellingsAndSerials() {
        XCTAssertEqual(MatchTags.tags(in: "Foo (US, EU) (Disc 1) [NPUB-30394]"), ["usa", "europe", "disc1", "npub30394"])
    }

    func testApplyingSetsTheSameFieldsAsFindMatch() {
        var existing = GameInfoOverrides()
        existing.year = "1999"
        let chosen = candidate("God Hand", source: "PCSX2", matchName: "SLUS-21503")
        let result = AutoMatchPolicy.applying(chosen, to: existing)
        XCTAssertEqual(result.year, "1999")
        XCTAssertEqual(result.matchName, "SLUS-21503")
        XCTAssertEqual(result.artworkAgentID, "agent-PCSX2")
        XCTAssertEqual(result.matchedEntry, chosen.matchedEntry)
    }

    // MARK: - Matcher

    func testMatcherSearchesEachGameOncePerSession() async {
        let source = FixedSource(displayName: "libretro", outcome: .found([candidate("Pac-Man", source: "libretro")]))
        let matcher = AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: AlwaysFound())
        let game = MetadataFixtures.game(title: "Pac-Man (Midway)")
        let first = await matcher.match(game)
        let second = await matcher.match(game)
        XCTAssertEqual(first?.title, "Pac-Man")
        XCTAssertNil(second)
    }

    func testMatcherSkipsGuessesWithoutAnImage() async {
        let source = FixedSource(displayName: "GameTDB", outcome: .found([
            candidate("The Shoot", source: "GameTDB", matchName: "BCES-01058"),
            candidate("The Shoot", source: "GameTDB", matchName: "BCUS-98180"),
        ]))
        let checker = StubChecker(["BCUS-98180": .found])
        let matcher = AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: checker)
        let pick = await matcher.match(MetadataFixtures.game(title: "The Shoot"))
        XCTAssertEqual(pick?.matchName, "BCUS-98180")
        XCTAssertEqual(checker.checked, ["BCES-01058", "BCUS-98180"])
    }

    func testMatcherTakesWhatTheFilesSingleOutWhenItHasAnImage() async {
        let source = FixedSource(displayName: "DOS game catalogs", outcome: .found([
            candidate("Indiana Jones and the Fate of Atlantis", source: "DOS game catalogs", evidence: .gameFiles),
        ]))
        let pinned = await AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: AlwaysFound()).match(dosGame("indyjones"))
        XCTAssertEqual(pinned?.title, "Indiana Jones and the Fate of Atlantis")

        let imageless = await AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: StubChecker()).match(dosGame("indyjones"))
        XCTAssertNil(imageless, "a match pins its artwork agent, so one without an image would hide the others' art")
    }

    func testMatcherGivesUpWhenNoGuessHasAnImage() async {
        let source = FixedSource(displayName: "libretro", outcome: .found([candidate("Pac-Man", source: "libretro")]))
        let matcher = AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: StubChecker())
        let game = MetadataFixtures.game(title: "Pac-Man")
        let pick = await matcher.match(game)
        XCTAssertNil(pick)
    }

    func testMatcherRetriesWhenAnImageHostWasUnreachable() async {
        let source = FixedSource(displayName: "libretro", outcome: .found([candidate("Pac-Man", source: "libretro")]))
        let checker = StubChecker(["Pac-Man": .unreachable])
        let matcher = AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: checker)
        let game = MetadataFixtures.game(title: "Pac-Man")
        _ = await matcher.match(game)
        _ = await matcher.match(game)
        XCTAssertEqual(checker.checked, ["Pac-Man", "Pac-Man"])
    }

    func testMatcherRetriesWhenASourceWasUnreachable() async {
        let source = FixedSource(displayName: "libretro", outcome: .failed("offline"))
        let matcher = AutoMatcher(catalog: MatchSearchCatalog(sources: [source]), checker: AlwaysFound())
        let game = MetadataFixtures.game()
        _ = await matcher.match(game)
        let retried = await matcher.match(game)
        XCTAssertNil(retried)
        // Still not marked as searched: a third call searches again too.
        let attemptedAgain = await matcher.match(game)
        XCTAssertNil(attemptedAgain)
    }

    // MARK: - Image check

    func testImageCheckAsksTheAgentTheMatchPins() async {
        let game = MetadataFixtures.game(emulatorID: "rpcs3", shortName: "Shoot, The (UK)", title: "The Shoot", consoleKey: "ps3")
        let http = StubHTTPClient(["https://art.gametdb.com/ps3/cover/US/BCUS98180.jpg": .ok(MetadataFixtures.jpeg)])
        let checker = MatchImageCheckerImpl(agents: [GameTDBAgent(database: NoGameTDBLookup())], http: http)
        let hit = MatchCandidate(title: "The Shoot", detail: "", sourceName: "GameTDB", matchName: "BCUS-98180", agentID: "gametdb")
        let miss = MatchCandidate(title: "The Shoot", detail: "", sourceName: "GameTDB", matchName: "BCES-01058", agentID: "gametdb")
        let found = await checker.check(hit, for: game)
        let missing = await checker.check(miss, for: game)
        XCTAssertEqual(found, .found)
        XCTAssertEqual(missing, .missing)
    }
}
