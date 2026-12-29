import Foundation

/// GameTDB: PlayStation 3 covers by title id, per region, and the
/// title's facts (genre, publisher, year, synopsis) from GameTDB's
/// database.
struct GameTDBAgent: SerialArtworkAgent, InfoAgent {
    let id = "gametdb"
    let displayName = "GameTDB (PS3)"

    let consoleKeys: [String]? = ["ps3"]
    private let database: GameTDBLookup

    /// `database` answers the info lookups; uses that only want cover URLs
    /// (Find Match) pass `NoGameTDBLookup`.
    init(database: GameTDBLookup) {
        self.database = database
    }

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        guard supports(query.game), let serial = query.serial else { return .notFound }
        return await database.metadata(titleID: serial.replacingOccurrences(of: "-", with: ""))
    }

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard supports(query.game), let serial = query.serial else { return [] }
        let titleID = serial.replacingOccurrences(of: "-", with: "")
        let folders: [(String, ArtworkKind)] = [("cover", .boxart), ("coverfullHQ", .boxWrap)]
        return folders.flatMap { folder, kind in
            Self.regions(forTitleID: titleID).compactMap { region in
                URL(string: "https://art.gametdb.com/ps3/\(folder)/\(region)/\(titleID).jpg")
                    .map { ArtworkCandidate(kind: kind, url: $0) }
            }
        }
    }

    /// The title's page on GameTDB, for a person to look at.
    func pageURL(serial: String, consoleKey: String) -> URL? {
        guard consoleKeys?.contains(consoleKey) == true else { return nil }
        return URL(string: "https://www.gametdb.com/PS3/\(serial.replacingOccurrences(of: "-", with: ""))")
    }

    /// The third letter of a title id is its region ("BLUS", "BCES",
    /// "NPHB"); the disc's own region first, then the others, since a
    /// cover is often filed under one region only. European covers are
    /// filed by language, so a European title tries the main ones.
    static func regions(forTitleID titleID: String) -> [String] {
        let byLetter: [Character: [String]] = [
            "U": ["US"],
            "E": ["EN", "FR", "DE", "ES", "IT"],
            "J": ["JA"],
            "K": ["KO"],
            "A": ["ZH"],
            "H": ["ZH"],
        ]
        let own = titleID.dropFirst(2).first.flatMap { byLetter[$0] } ?? []
        return own + ["US", "EN", "JA"].filter { !own.contains($0) }
    }
}

/// A GameTDB lookup with no database behind it.
struct NoGameTDBLookup: GameTDBLookup {
    func metadata(titleID: String) async -> AgentLookup<GameMetadata> {
        .failed("no GameTDB database configured")
    }
}
