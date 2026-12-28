import Foundation

/// Orders, without asking, the entries an unmatched game might be matched
/// to, best guess first. An entry the game's own files single out
/// (`MatchEvidence.gameFiles`) comes first whatever its title: the files
/// say more than a name on disk ("Indyjones"). Then exact titles (tags,
/// case and punctuation folded away) before close ones; within each, the
/// earlier source (an emulator's own disc database before the libretro
/// image names), then the entry whose tags agree most with the game's own
/// (its serial, region, disc number). Demos, betas and the like are never
/// guessed for a game that is not one. Anything else is left for Get
/// Info's Find Match.
///
/// Being the search's only result is no evidence on its own: a title
/// search lists whatever is merely alike, so a sole result is as often
/// the only near miss ("Carmdemo" finds only "Car", "Alientrilogy" only
/// "Alien") as the game.
enum AutoMatchPolicy {
    /// Least `TitleSearch.similarity` for a close title: "Shadow of the
    /// Colosus Ico" and "ICO & Shadow of the Colossus" pass; "Time Crisis"
    /// and "Time Crisis Project Titan" do not.
    static let closeTitleOverlap = 0.75

    static func guesses(
        _ batches: [MatchSearchBatch],
        query: String,
        game: GameDefinition,
        sourceOrder: [String]
    ) -> [MatchCandidate] {
        let queryWords = TitleSearch.keyWords(query)
        guard !queryWords.isEmpty else { return [] }
        let gameTags = MatchTags(game: game)
        let rank = { (name: String) in sourceOrder.firstIndex(of: name) ?? sourceOrder.count }
        var scored: [(candidate: MatchCandidate, score: (Int, Int, Int, Int, String))] = []
        for batch in batches {
            guard case .found(let candidates) = batch.outcome else { continue }
            for candidate in candidates {
                let closeness = candidate.evidence == .gameFiles
                    ? filesCloseness
                    : closeness(of: candidate.title, to: queryWords)
                guard let closeness else { continue }
                let tags = MatchTags(candidate: candidate)
                guard gameTags.isPreRelease || !tags.isPreRelease else { continue }
                let agreement = gameTags.agreement(with: tags, matchName: candidate.matchName, serial: game.serial)
                scored.append((candidate, (closeness, rank(batch.sourceName), -agreement, candidate.title.count, candidate.title)))
            }
        }
        return scored.sorted { $0.score < $1.score }.map(\.candidate)
    }

    /// The game's overrides with `candidate` as its match, exactly as
    /// choosing it in Find Match would leave them.
    static func applying(_ candidate: MatchCandidate, to overrides: GameInfoOverrides) -> GameInfoOverrides {
        var matched = overrides
        matched.matchName = candidate.matchName
        matched.artworkAgentID = candidate.agentID
        matched.matchedEntry = candidate.matchedEntry
        return matched
    }

    /// Ranks an entry the game's files single out ahead of every title.
    private static let filesCloseness = -1

    /// 0 for the same title, 1 for a close one, nil otherwise. A close
    /// title has the same numbers ("Time Crisis 3" is another game than
    /// "Time Crisis") and is alike enough (`TitleSearch.similarity`): a
    /// typo, or a word more or less in a long title. One word that merely
    /// starts another is another game ("Shadow" and "Shadowgate", "Okami"
    /// and "Okamiden", a file name run together like "Wolf3d" and "Wolf"),
    /// however alike `similarity` finds them.
    private static func closeness(of title: String, to queryWords: [String]) -> Int? {
        let titleWords = TitleSearch.keyWords(title)
        if titleWords == queryWords { return 0 }
        guard TitleSearch.numbers(titleWords) == TitleSearch.numbers(queryWords) else { return nil }
        if titleWords.count == 1, queryWords.count == 1,
           titleWords[0].hasPrefix(queryWords[0]) || queryWords[0].hasPrefix(titleWords[0]) {
            return nil
        }
        return TitleSearch.similarity(queryWords, titleWords) >= closeTitleOverlap ? 1 : nil
    }
}

/// The tags of a name ("(USA) (Disc 1)", "[NPUB30394]") and of a search
/// entry's details ("NPUB-30394 · USA"), folded for comparing.
struct MatchTags: Equatable {
    let tags: Set<String>
    /// Whether a tag names a demo, beta, ...: "(Demo)", "(Beta 2)",
    /// "(Cingular Wireless Demo)".
    let isPreRelease: Bool

    /// Tags that mark a release nobody wants as a guess for a full game.
    private static let preRelease = ["demo", "beta", "proto", "prototype", "sample", "kiosk", "review", "trial"]
    /// Short region spellings -> the Redump ones the sources use.
    private static let aliases = ["us": "usa", "eu": "europe", "jp": "japan", "jpn": "japan", "uk": "europe"]
    /// A shared serial says more than any number of shared regions.
    private static let serialWeight = 5

    init(game: GameDefinition) {
        self.init(names: [game.shortName, game.title], details: [])
    }

    init(candidate: MatchCandidate) {
        self.init(names: [candidate.title], details: candidate.detail.components(separatedBy: "·"))
    }

    private init(names: [String], details: [String]) {
        let raw = names.flatMap(Self.rawTags) + details
        tags = Set(raw.map(Self.fold).filter { !$0.isEmpty })
        isPreRelease = raw.contains { tag in TitleSearch.words(tag).contains { Self.preRelease.contains($0) } }
    }

    /// How well `other` fits: one point per shared tag, more for the
    /// game's own serial.
    func agreement(with other: MatchTags, matchName: String, serial: String?) -> Int {
        let shared = tags.intersection(other.tags)
        var points = shared.reduce(0) { $0 + (DiscSerial.fromAny($1.uppercased()) == nil ? 1 : Self.serialWeight) }
        if let serial, Self.fold(serial) == Self.fold(matchName), !shared.contains(Self.fold(serial)) {
            points += Self.serialWeight
        }
        return points
    }

    /// "Foo (USA, Europe) (Disc 1) [NPUB30394]" -> usa, europe, disc1,
    /// npub30394.
    static func tags(in name: String) -> Set<String> {
        Set(rawTags(in: name).map(fold).filter { !$0.isEmpty })
    }

    /// "Foo (USA, Europe) (Disc 1)" -> "USA", " Europe", "Disc 1".
    private static func rawTags(in name: String) -> [String] {
        name.matches(of: /[\(\[]([^\)\]]*)[\)\]]/).flatMap { $0.1.split(separator: ",").map(String.init) }
    }

    private static func fold(_ tag: String) -> String {
        let folded = tag.lowercased().filter { $0.isLetter || $0.isNumber }
        return aliases[folded] ?? folded
    }
}

/// What checking a guess for an image found.
enum MatchImageCheck: Equatable, Sendable {
    case found
    case missing
    /// A source could not be asked (offline, rate limited): try later.
    case unreachable
}

/// Whether matching a game to a candidate would give it an image.
protocol MatchImageChecking: Sendable {
    func check(_ candidate: MatchCandidate, for game: GameDefinition) async -> MatchImageCheck
}

/// Asks the artwork agents the match would pin, as the fetcher would after
/// the match: a guess whose source has no picture is no better than none.
struct MatchImageCheckerImpl: MatchImageChecking {
    let agents: [ArtworkAgent]
    let http: HTTPClient

    func check(_ candidate: MatchCandidate, for game: GameDefinition) async -> MatchImageCheck {
        let request = ArtworkRequest(game: game, overrides: AutoMatchPolicy.applying(candidate, to: GameInfoOverrides()))
        let selected = ArtworkAgentSelection.agents(for: request, from: agents)
        let query = AgentQuery(game: game, matchName: request.matchName)
        var unreachable = false
        for attempt in ArtworkFetcher.attempts(for: request, agents: selected, query: query) {
            switch ArtworkDownload(await http.get(attempt.candidate.url)) {
            case .image: return .found
            case .absent: continue
            case .transient: unreachable = true
            }
        }
        return unreachable ? .unreachable : .missing
    }
}

/// Searches the match sources for games nobody has matched yet and keeps
/// the first guess that has an image. Each game is searched once a
/// session, unless a source could not be reached.
actor AutoMatcher {
    /// Most guesses checked for an image per game.
    static let maxChecks = 4

    private let catalog: MatchSearchCatalog
    private let checker: MatchImageChecking
    private var attempted: Set<String> = []

    init(catalog: MatchSearchCatalog, checker: MatchImageChecking) {
        self.catalog = catalog
        self.checker = checker
    }

    /// Lets the next `match` search again for these games.
    func forget(_ gameIDs: Set<String>) {
        attempted.subtract(gameIDs)
    }

    /// The best guess for `game` that has an image, or nil (none, or
    /// already searched).
    func match(_ game: GameDefinition) async -> MatchCandidate? {
        guard attempted.insert(game.id).inserted else { return nil }
        let query = TitleSearch.initialQuery(for: game, matchName: nil)
        var batches: [MatchSearchBatch] = []
        for await batch in catalog.search(query, for: game) {
            batches.append(batch)
        }
        var unreachable = batches.contains { if case .failed = $0.outcome { true } else { false } }
        let guesses = AutoMatchPolicy.guesses(batches, query: query, game: game, sourceOrder: catalog.sources.map(\.displayName))
        for guess in guesses.prefix(Self.maxChecks) {
            switch await checker.check(guess, for: game) {
            case .found: return guess
            case .missing: continue
            case .unreachable: unreachable = true
            }
        }
        if unreachable {
            attempted.remove(game.id) // offline or rate limited: try again later
        }
        return nil
    }
}
