import Foundation

/// The cover repositories PCSX2 and DuckStation themselves download from:
/// one box art per disc serial, so a match never depends on title spelling.
struct SerialCoverAgent: SerialArtworkAgent {
    let id = "serial-covers"
    let displayName = String(localized: "PlayStation Covers (by serial)")

    /// Console key -> GitHub repository.
    private static let repositories = [
        "ps2": "xlenore/ps2-covers",
        "psx": "xlenore/psx-covers",
    ]

    var consoleKeys: [String]? {
        Self.repositories.keys.sorted()
    }

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard let repository = Self.repositories[query.game.consoleKey], let serial = query.serial,
              let url = URL(string: "https://raw.githubusercontent.com/\(repository)/main/covers/default/\(serial).jpg")
        else { return [] }
        return [ArtworkCandidate(kind: .boxart, url: url)]
    }

    /// The cover's page on GitHub, for a person to look at.
    func pageURL(serial: String, consoleKey: String) -> URL? {
        Self.repositories[consoleKey].flatMap {
            URL(string: "https://github.com/\($0)/blob/main/covers/default/\(serial).jpg")
        }
    }
}
