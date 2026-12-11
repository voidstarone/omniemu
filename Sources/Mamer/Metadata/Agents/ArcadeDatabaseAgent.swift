import Foundation

/// Arcade Database (adb.arcadeitalia.net): images and facts for every
/// MAME machine, keyed by set name.
struct ArcadeDatabaseAgent: ArtworkAgent, InfoAgent {
    let id = "arcade-database"
    let displayName = "Arcade Database (arcadeitalia.net)"
    let consoleKeys: [String]? = ["arcade"]
    let http: HTTPClient

    private static let host = "https://adb.arcadeitalia.net"

    private static let media: [(String, ArtworkKind)] = [
        ("ingame", .snap), ("title", .title), ("flyer", .flyer),
    ]

    func supports(_ game: GameDefinition) -> Bool {
        game.consoleKey == "arcade" && !game.isBios
    }

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard supports(query.game) else { return [] }
        return Self.media.flatMap { path, kind in
            query.setNames.compactMap { setName in
                setName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                    .flatMap { URL(string: "\(Self.host)/media/mame/machines/\($0)/\(path)") }
                    .map { ArtworkCandidate(kind: kind, url: $0) }
            }
        }
    }

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        guard let setName = query.setNames.first, let url = Self.queryURL(setName: setName) else {
            return .notFound
        }
        switch await http.get(url) {
        case .ok(let data):
            return Self.metadata(fromResponse: data).map { .found($0) } ?? .notFound
        case .status(400), .status(404):
            // The service answers 400 for a set name it does not know.
            return .notFound
        case .status(let code):
            return .failed("HTTP \(code)")
        case .failed(let message):
            return .failed(message)
        }
    }

    private static func queryURL(setName: String) -> URL? {
        var components = URLComponents(string: "\(host)/service_scraper.php")
        components?.queryItems = [
            URLQueryItem(name: "ajax", value: "query_mame"),
            URLQueryItem(name: "game_name", value: setName),
        ]
        return components?.url
    }

    // MARK: - Response decoding

    private struct Response: Decodable {
        let result: [Entry]
    }

    private struct Entry: Decodable {
        let manufacturer: String?
        let genre: String?
        let year: String?
        let history: String?
        let players: Int?

        private enum CodingKeys: String, CodingKey {
            case manufacturer, genre, year, history, players
        }

        /// Lenient: the service is loose about types (numbers arrive as
        /// numbers or strings), and one odd field must not lose the rest.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) -> String? {
                if let string = try? container.decode(String.self, forKey: key) { return string }
                return (try? container.decode(Int.self, forKey: key)).map(String.init)
            }
            manufacturer = text(.manufacturer)
            genre = text(.genre)
            year = text(.year)
            history = text(.history)
            players = text(.players).flatMap(Int.init)
        }
    }

    /// Nil when the response is not the expected JSON or lists no machine.
    static func metadata(fromResponse data: Data) -> GameMetadata? {
        guard let entry = (try? JSONDecoder().decode(Response.self, from: data))?.result.first else { return nil }
        func nonEmpty(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return GameMetadata(
            year: nonEmpty(entry.year),
            publisher: nonEmpty(entry.manufacturer),
            genre: nonEmpty(entry.genre),
            summary: entry.history.flatMap(summary(fromHistory:)),
            players: entry.players.flatMap { $0 > 0 ? $0 : nil }
        )
    }

    /// The description part of a history.dat entry: everything before the
    /// first "- SECTION -" heading, without the "published N years ago"
    /// opener, capped so thousands of games stay a small file.
    static func summary(fromHistory history: String) -> String? {
        let text = history.replacingOccurrences(of: "\r\n", with: "\n")
        let body = text.firstRange(of: /\n- [A-Z ]+ -/).map { text[..<$0.lowerBound] } ?? text[...]
        var paragraphs = body.split(separator: "\n\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let first = paragraphs.first, first.hasSuffix("ago:") {
            paragraphs.removeFirst()
        }
        let summary = paragraphs.joined(separator: "\n\n")
        return summary.isEmpty ? nil : String(summary.prefix(1200))
    }
}
