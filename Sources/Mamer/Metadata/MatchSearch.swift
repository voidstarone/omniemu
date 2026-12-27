import Foundation

/// One entry a source knows, offered in Get Info's "Find Match" search.
/// Choosing it makes `matchName` the game's "match as" override and pins
/// the game's artwork to `agentID`, the agent that uses that key.
struct MatchCandidate: Equatable, Sendable {
    /// What the source calls the game ("BloodRayne").
    let title: String
    /// Secondary facts: serial, region, the image kinds on offer.
    let detail: String
    /// The source's name, shown in its own column.
    let sourceName: String
    /// The key the agents look the game up under: a serial or a title.
    let matchName: String
    /// The artwork agent that reads `matchName`.
    let agentID: String
    /// The entry's page in the source, so the user can check it.
    var link: URL?
    /// Why the source offers it: for its name, or because the game's own
    /// files single it out.
    var evidence: MatchEvidence = .title

    /// What Get Info keeps of the choice, to show and link it later.
    var matchedEntry: MatchedEntry {
        MatchedEntry(title: title, sourceName: sourceName, link: link)
    }
}

/// What a source offers a candidate on, which decides how far
/// auto-matching may trust it (`AutoMatchPolicy`).
enum MatchEvidence: Equatable, Sendable {
    /// Its name resembles the text searched for; nothing more is known.
    case title
    /// The game's own files (names, sizes, checksums) point at this entry
    /// and at no other nearly as well, whatever the game is called on
    /// disk ("indyjones.zip" is "Indiana Jones and the Fate of Atlantis").
    case gameFiles
}

enum MatchSearchOutcome: Equatable, Sendable {
    case found([MatchCandidate])
    /// The source could not be searched (no catalog, offline, ...).
    case failed(String)
}

/// A source the user can search by name for the entry a game should be
/// matched to, in the manner of Plex's Fix Match. Each source searches its
/// own catalog; adding one is one type plus one line in
/// `MatchSearchCatalog.standard`.
protocol MatchSearchSource: Sendable {
    var displayName: String { get }
    /// True when the source has a catalog for the game's platform.
    func supports(_ game: GameDefinition) -> Bool
    func search(_ text: String, for game: GameDefinition) async -> MatchSearchOutcome
}

/// What one source answered, as the search streams it to the sheet.
struct MatchSearchBatch: Sendable {
    let sourceName: String
    let outcome: MatchSearchOutcome
}

/// The search sources this build ships, for one config.
struct MatchSearchCatalog: Sendable {
    let sources: [MatchSearchSource]

    /// The disc databases first (a serial is an exact key): the
    /// emulators' own, then GameTDB's PS3 list, which has PSN titles; then
    /// the DOS catalogs (libretro's dat, the Total DOS Collection); then
    /// the libretro image names for every platform.
    static func standard(
        config: AppConfig,
        http: HTTPClient,
        fs: FileSystem
    ) -> MatchSearchCatalog {
        let executable = { (id: String) in config.emulators.first { $0.id == id }?.executable }
        var sources: [MatchSearchSource] = []
        if let pcsx2 = executable(BackendID.pcsx2) {
            sources.append(DiscCatalogMatchSource(
                displayName: "PCSX2 game index",
                consoleKey: "ps2",
                catalog: DiscCatalog(load: DiscCatalog.loader(
                    candidates: GameIndexStore.standardCandidates(executable: pcsx2), fs: fs, parse: GameIndexStore.catalogEntries
                )),
                missingHint: "GameIndex.yaml not found next to the PCSX2 set in Preferences."
            ))
        }
        if let duckStation = executable(BackendID.duckStation) {
            sources.append(DiscCatalogMatchSource(
                displayName: "DuckStation game database",
                consoleKey: "psx",
                catalog: DiscCatalog(load: DiscCatalog.loader(
                    candidates: DuckStationGameDB.standardCandidates(executable: duckStation).filter { $0.pathExtension == "yaml" },
                    fs: fs,
                    parse: DuckStationGameDB.catalogEntries
                )),
                missingHint: "gamedb.yaml not found in the DuckStation set in Preferences."
            ))
        }
        sources.append(DiscCatalogMatchSource(
            displayName: "GameTDB PS3 titles",
            consoleKey: RPCS3Provider.console.key,
            catalog: DiscCatalog(load: GameTDBTitleList(
                http: http,
                cacheFile: config.paths.cacheDirectory.appendingPathComponent("gametdb-ps3.json"),
                fs: fs
            ).entries),
            missingHint: "GameTDB's PS3 title list could not be downloaded.",
            covers: GameTDBAgent()
        ))
        let thumbnails = LibretroThumbnailsAgent(thumbnailSystems: config.thumbnailSystems)
        if executable(BackendID.dosboxStaging) != nil {
            sources.append(DOSDatMatchSource(
                catalogs: DOSGameCatalogStore.standard(cacheDirectory: config.paths.cacheDirectory, http: http, fs: fs),
                evidenceReader: DOSGameEvidenceReaderImpl(fs: fs),
                artworkAgentID: thumbnails.id
            ))
        }
        sources.append(LibretroIndexMatchSource(
            thumbnails: thumbnails,
            index: LibretroThumbnailIndex(
                http: http,
                cacheDirectory: config.paths.cacheDirectory.appendingPathComponent("libretro-index", isDirectory: true),
                fs: fs
            )
        ))
        return MatchSearchCatalog(sources: sources)
    }

    /// Every source that supports the game, searched in parallel; each
    /// one's answer is yielded as soon as it arrives.
    func search(_ text: String, for game: GameDefinition) -> AsyncStream<MatchSearchBatch> {
        let sources = sources.filter { $0.supports(game) }
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: MatchSearchBatch.self) { group in
                    for source in sources {
                        group.addTask {
                            MatchSearchBatch(sourceName: source.displayName, outcome: await source.search(text, for: game))
                        }
                    }
                    for await batch in group {
                        continuation.yield(batch)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Pure title matching shared by the search sources and the serial
/// lookups: case, accents, punctuation and the word "the" never decide a
/// match.
enum TitleSearch {
    /// Most results one source returns; a short query such as "the"
    /// would otherwise list a whole catalog.
    static let resultLimit = 100

    /// "The Operative - No One Lives Forever (Eu)" ->
    /// "operative no one lives forever": the comparison key, tags in
    /// parentheses dropped. No locale, so every machine folds alike.
    static func key(_ title: String) -> String {
        keyWords(title).joined(separator: " ")
    }

    /// `words` of the title without its tags in parentheses.
    static func keyWords(_ title: String) -> [String] {
        splitWords(title).key
    }

    /// The title's `words`, those outside parentheses apart from those
    /// inside, folded once. A scan, not a regular expression: ranking runs
    /// it over a whole console's list.
    static func splitWords(_ title: String) -> (key: [String], tags: [String]) {
        var untagged = ""
        var tagged = ""
        var rest = Substring(title)
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            untagged += rest[..<open]
            untagged += " "
            tagged += rest[open ... close]
            tagged += " "
            rest = rest[rest.index(after: close)...]
        }
        untagged += rest
        return (words(untagged), tagged.isEmpty ? [] : words(tagged))
    }

    /// Folded words, tags included, sequel numerals as digits:
    /// "Time Crisis II (USA)" -> ["time", "crisis", "2", "usa"].
    static func words(_ text: String) -> [String] {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { romanNumerals[String($0)] ?? String($0) }
            .filter { $0 != "the" }
    }

    /// "II" to "X": sequels are spelled both ways across sources. "I" is
    /// left alone; it is far more often the word.
    private static let romanNumerals = [
        "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10",
    ]

    /// The items whose titles match `query`, best first. A title holding
    /// every query word (a query word matches the start of a title word,
    /// so "crisis 2" finds "Time Crisis 2" and "tim" finds "Time") ranks
    /// first: the same title, then titles that start with the query, then
    /// the rest. Below them come titles that are only alike
    /// (`similarity` at least `fuzzyMinimum`: a typo, a missing or extra
    /// word), most alike first. Shorter titles before longer ones. An item
    /// may carry several titles (a Japanese release's English name); its
    /// best one counts.
    static func rank<Item>(_ items: [Item], query: String, titles: (Item) -> [String]) -> [Item] {
        let queryWords = words(query)
        guard !queryWords.isEmpty else { return [] }
        let queryKey = queryWords.joined(separator: " ")
        let scored: [(item: Item, score: (Int, Int, Int, String))] = items.compactMap { item in
            titles(item).compactMap { score(title: $0, queryWords: queryWords, queryKey: queryKey) }.min(by: <)
                .map { (item, $0) }
        }
        return scored.sorted { $0.score < $1.score }.prefix(resultLimit).map(\.item)
    }

    /// The words that are numbers: a title's sequel and year.
    static func numbers(_ words: [String]) -> Set<String> {
        Set(words.filter { $0.allSatisfy(\.isNumber) })
    }

    /// Least `similarity` for a title that lacks some query word to be
    /// listed at all.
    static let fuzzyMinimum = 0.6

    /// How alike two titles' words are, 0...1 (Dice coefficient over
    /// paired words): each word of `a` pairs with the most alike unpaired
    /// word of `b`. The same word counts 1; a typo or a shortened word
    /// ("colosus", "collector" for "collectors") less. Numbers pair only
    /// with the same number.
    static func similarity(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var unpaired = b
        var total = 0.0
        for word in a {
            let best = unpaired.indices.map { (index: $0, score: wordSimilarity(word, unpaired[$0])) }.max { $0.score < $1.score }
            guard let best, best.score > 0 else { continue }
            total += best.score
            unpaired.remove(at: best.index)
        }
        return 2 * total / Double(a.count + b.count)
    }

    /// The most `similarity` could be: words pair only when they start
    /// alike, so this counts first letters alone. Cheap enough to skip the
    /// full comparison for nearly every title in a list.
    private static func similarityBound(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var firstLetters = b.compactMap(\.first)
        var pairable = 0
        for first in a.compactMap(\.first) {
            guard let index = firstLetters.firstIndex(of: first) else { continue }
            firstLetters.remove(at: index)
            pairable += 1
        }
        return 2 * Double(pairable) / Double(a.count + b.count)
    }

    /// 1 for the same word; 0.8 for a prefix of 3+ letters or one edit in
    /// a word of 4+ (first letter kept); 0.6 for two edits in a word of
    /// 7+; else 0.
    private static func wordSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        guard !a.allSatisfy(\.isNumber), !b.allSatisfy(\.isNumber) else { return 0 }
        let shorter = min(a.count, b.count)
        if shorter >= 3, a.hasPrefix(b) || b.hasPrefix(a) { return 0.8 }
        // Typos seldom hit the first letter; checking it first keeps a
        // whole console's list quick to rank.
        guard shorter >= 4, a.first == b.first, abs(a.count - b.count) <= 2 else { return 0 }
        switch editDistance(Array(a), Array(b), limit: 2) {
        case 1: return 0.8
        case 2 where shorter >= 7: return 0.6
        default: return 0
        }
    }

    /// Levenshtein distance, or `limit + 1` once it is certainly above
    /// `limit`.
    private static func editDistance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        var previous = Array(0 ... b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, y) in b.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1))
            }
            if current.min()! > limit { return limit + 1 }
            previous = current
        }
        return previous[b.count]
    }

    /// The text a match search starts with: the typed match when it is a
    /// name, else the game's title without its tags ("Bloodrayne (Eu)"
    /// -> "Bloodrayne"), which every source spells its own way.
    static func initialQuery(for game: GameDefinition, matchName: String?) -> String {
        if let matchName, DiscSerial.fromAny(matchName) == nil { return matchName }
        let bare = game.title
            .replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return bare.isEmpty ? game.title : bare
    }

    /// Lower is better; nil when the title is neither a match nor alike.
    private static func score(title: String, queryWords: [String], queryKey: String) -> (Int, Int, Int, String)? {
        let (keyWords, tagWords) = splitWords(title)
        if queryWords.allSatisfy({ word in keyWords.contains { $0.hasPrefix(word) } || tagWords.contains { $0.hasPrefix(word) } }) {
            let titleKey = keyWords.joined(separator: " ")
            let closeness = titleKey == queryKey ? 0 : titleKey.hasPrefix(queryKey) ? 1 : 2
            return (closeness, 0, title.count, title)
        }
        // "Time Crisis 2" is never alike "Time Crisis 3".
        guard numbers(queryWords).isSubset(of: numbers(keyWords)) else { return nil }
        guard similarityBound(queryWords, keyWords) >= fuzzyMinimum else { return nil }
        let alike = similarity(queryWords, keyWords)
        guard alike >= fuzzyMinimum else { return nil }
        return (3, -Int(alike * 1000), title.count, title)
    }
}
