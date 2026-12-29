import Foundation

/// GameTDB's GameCube and Wii covers, by the game id on the disc, so a
/// match never depends on title spelling.
struct NintendoDiscCoverAgent: SerialArtworkAgent {
    let id = "gametdb-wii"
    let displayName = "GameTDB (GameCube, Wii)"
    let consoleKeys: [String]? = [DolphinProvider.gameCube.key, DolphinProvider.wii.key]

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard supports(query.game), let gameID = query.serial else { return [] }
        let folders: [(String, ArtworkKind)] = [("cover", .boxart), ("coverfullHQ", .boxWrap)]
        return folders.flatMap { folder, kind in
            Self.regions(forGameID: gameID).compactMap { region in
                // GameTDB files both consoles' covers under "wii".
                URL(string: "https://art.gametdb.com/wii/\(folder)/\(region)/\(gameID).png")
                    .map { ArtworkCandidate(kind: kind, url: $0) }
            }
        }
    }

    /// The game's page on GameTDB, for a person to look at.
    func pageURL(serial: String, consoleKey: String) -> URL? {
        guard consoleKeys?.contains(consoleKey) == true else { return nil }
        return URL(string: "https://www.gametdb.com/Wii/\(serial)")
    }

    /// The fourth letter of a game id is its region. European covers are
    /// filed by language: English first, except for one-country releases.
    static func regions(forGameID gameID: String) -> [String] {
        let byLetter: [Character: [String]] = [
            "E": ["US"],
            "J": ["JA"],
            "K": ["KO"],
            "W": ["ZH"],
            "D": ["DE"],
            "F": ["FR"],
            "I": ["IT"],
            "S": ["ES"],
        ]
        let own = gameID.dropFirst(3).first.flatMap { byLetter[$0] } ?? ["EN", "FR", "DE", "ES", "IT"]
        return own + ["US", "EN", "JA"].filter { !own.contains($0) }
    }
}
