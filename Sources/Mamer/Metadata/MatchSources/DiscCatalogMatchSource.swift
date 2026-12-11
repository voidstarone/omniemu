import Foundation

/// One disc an emulator's own database lists.
struct DiscCatalogEntry: Equatable, Sendable {
    let serial: String
    let title: String
    /// Another spelling worth matching, such as a Japanese release's
    /// English name.
    var alternateTitle: String?
    /// The database's region code ("PAL-M5"), when it has one apart from
    /// the title.
    var region: String?

    var searchTitles: [String] {
        [title] + (alternateTitle.map { [$0] } ?? [])
    }
}

/// A disc database read on first search and kept: the files are a few
/// megabytes and parsed once per lookup set. An empty read is not kept,
/// so a database that was missing or offline is tried again next search.
actor DiscCatalog {
    private let load: @Sendable () async -> [DiscCatalogEntry]
    private var entries: [DiscCatalogEntry]?

    init(load: @escaping @Sendable () async -> [DiscCatalogEntry]) {
        self.load = load
    }

    func all() async -> [DiscCatalogEntry] {
        if let entries { return entries }
        let loaded = await load()
        if !loaded.isEmpty { entries = loaded }
        return loaded
    }

    /// The first candidate file that reads and parses to any entry.
    static func loader(
        candidates: [URL],
        fs: FileSystem,
        parse: @escaping @Sendable (String) -> [DiscCatalogEntry]
    ) -> @Sendable () -> [DiscCatalogEntry] {
        {
            for candidate in candidates {
                guard let data = try? fs.readData(from: candidate),
                      let text = String(data: data, encoding: .utf8) else { continue }
                let entries = parse(text)
                if !entries.isEmpty { return entries }
            }
            return []
        }
    }
}

/// An artwork agent that looks a game up by its serial and can show a
/// person the page it reads.
protocol SerialArtworkAgent: ArtworkAgent {
    func pageURL(serial: String, consoleKey: String) -> URL?
}

/// Searches a disc database (PCSX2's GameIndex, DuckStation's gamedb,
/// GameTDB's PS3 titles). A match is a disc serial, which `covers` reads,
/// so the choice never depends on title spelling again.
struct DiscCatalogMatchSource: MatchSearchSource {
    let displayName: String
    let consoleKey: String
    let catalog: DiscCatalog
    /// Shown when the database cannot be read.
    let missingHint: String
    /// The agent a chosen serial pins the game's artwork to.
    var covers: any SerialArtworkAgent = SerialCoverAgent()

    func supports(_ game: GameDefinition) -> Bool {
        game.consoleKey == consoleKey
    }

    func search(_ text: String, for game: GameDefinition) async -> MatchSearchOutcome {
        let entries = await catalog.all()
        guard !entries.isEmpty else { return .failed(missingHint) }
        return .found(TitleSearch.rank(entries, query: text, titles: \.searchTitles).map { entry in
            MatchCandidate(
                title: entry.alternateTitle.map { "\(entry.title) (\($0))" } ?? entry.title,
                detail: [entry.serial, entry.region].compactMap { $0 }.joined(separator: " · "),
                sourceName: displayName,
                matchName: entry.serial,
                agentID: covers.id,
                link: covers.pageURL(serial: entry.serial, consoleKey: consoleKey)
            )
        })
    }
}
