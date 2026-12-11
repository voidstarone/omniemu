import Foundation

/// GameTDB: PlayStation 3 covers by title id, per region.
struct GameTDBAgent: SerialArtworkAgent {
    let id = "gametdb"
    let displayName = "GameTDB (PS3 covers)"

    let consoleKeys: [String]? = ["ps3"]

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard supports(query.game), let serial = query.serial else { return [] }
        let titleID = serial.replacingOccurrences(of: "-", with: "")
        return Self.regions(forTitleID: titleID).compactMap { region in
            URL(string: "https://art.gametdb.com/ps3/cover/\(region)/\(titleID).jpg")
                .map { ArtworkCandidate(kind: .boxart, url: $0) }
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
