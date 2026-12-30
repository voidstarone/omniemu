import Foundation

/// The IGDB lookups the IGDB agent makes, behind a protocol so the agent is
/// tested without the network.
protocol IGDBQuerying: Sendable {
    /// False when this build names no service to ask.
    var isAvailable: Bool { get }
    /// The best match for the first of `titles` IGDB finds on the platform.
    func game(titles: [String], platformID: Int) async -> AgentLookup<GameMetadata>
}

/// Asks IGDB through OmniEmu's proxy (Server/igdb-proxy, served at
/// omniemu.voidstar.one/api/igdb), which holds the Twitch credentials IGDB
/// needs: the app sends a title and platform, the proxy answers with
/// IGDB's own JSON. Requests are spaced to stay inside the proxy's limit
/// of 60 a minute per address; when it still answers 429, the lookup waits
/// out the minute and tries once more.
final class IGDBProxyClient: IGDBQuerying {
    static let searchPath = "v1/games/search"
    static let appKeyHeader = "X-OmniEmu-Key"

    private let service: OmniEmuService
    private let http: HTTPRequestSending
    private let pacer: RequestPacer
    private let wait: @Sendable (Duration) async -> Void

    init(
        service: OmniEmuService,
        http: HTTPRequestSending,
        minimumInterval: Duration = .milliseconds(1050),
        wait: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.service = service
        self.http = http
        pacer = RequestPacer(minimumInterval: minimumInterval)
        self.wait = wait
    }

    var isAvailable: Bool { true }

    func game(titles: [String], platformID: Int) async -> AgentLookup<GameMetadata> {
        for title in titles {
            let searchText = GameGrouping.normalizedTitle(title)
            guard !searchText.isEmpty else { continue }
            switch await search(searchText, platformID: platformID, retryingRateLimit: true) {
            case .found(let results):
                if let best = IGDBResponse.bestMatch(results, for: MetadataTitleKey.make(title)) {
                    return .found(best)
                }
            case .notFound:
                continue
            case .failed(let message):
                return .failed(message)
            }
        }
        return .notFound
    }

    private func search(_ title: String, platformID: Int, retryingRateLimit: Bool) async -> AgentLookup<[IGDBResponse.Game]> {
        await pacer.waitForTurn()
        switch await http.send(request(title: title, platformID: platformID)) {
        case .ok(let data):
            guard let games = try? JSONDecoder().decode([IGDBResponse.Game].self, from: data) else {
                return .failed(String(localized: "unexpected answer from the IGDB service"))
            }
            return games.isEmpty ? .notFound : .found(games)
        case .status(400):
            // The service refused the title (nothing left once cleaned).
            return .notFound
        case .status(429) where retryingRateLimit:
            await wait(.seconds(60))
            return await search(title, platformID: platformID, retryingRateLimit: false)
        case .status(let code):
            return .failed(String(localized: "the IGDB service answered HTTP \(code)"))
        case .failed(let message):
            return .failed(message)
        }
    }

    func request(title: String, platformID: Int) -> URLRequest {
        var request = URLRequest(url: service.baseURL.appendingPathComponent(Self.searchPath))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !service.appKey.isEmpty {
            request.setValue(service.appKey, forHTTPHeaderField: Self.appKeyHeader)
        }
        request.httpBody = try? JSONEncoder().encode(SearchBody(title: title, platformID: platformID))
        return request
    }

    private struct SearchBody: Encodable {
        let title: String
        let platformID: Int
    }
}

/// Spaces requests at least `minimumInterval` apart, shared by every lookup.
actor RequestPacer {
    private let minimumInterval: Duration
    private var lastRequest: ContinuousClock.Instant?

    init(minimumInterval: Duration) {
        self.minimumInterval = minimumInterval
    }

    func waitForTurn() async {
        let clock = ContinuousClock()
        if let lastRequest {
            let next = lastRequest.advanced(by: minimumInterval)
            if next > clock.now {
                try? await clock.sleep(until: next)
            }
        }
        lastRequest = clock.now
    }
}

/// IGDB's wire format (the proxy passes it through), and the pure rules for
/// reading it.
enum IGDBResponse {
    struct Game: Decodable, Equatable, Sendable {
        struct Named: Decodable, Equatable, Sendable {
            let name: String?
        }

        struct InvolvedCompany: Decodable, Equatable, Sendable {
            let company: Named?
            let publisher: Bool?
        }

        struct MultiplayerMode: Decodable, Equatable, Sendable {
            let offlinemax: Int?
            let offlinecoopmax: Int?
        }

        let name: String
        let firstReleaseDate: Int?
        let summary: String?
        let genres: [Named]?
        let involvedCompanies: [InvolvedCompany]?
        let multiplayerModes: [MultiplayerMode]?

        private enum CodingKeys: String, CodingKey {
            case name, summary, genres
            case firstReleaseDate = "first_release_date"
            case involvedCompanies = "involved_companies"
            case multiplayerModes = "multiplayer_modes"
        }
    }

    /// The result named exactly like the game, else the first one whose
    /// name contains the title or is contained in it; nil when none is
    /// close enough to trust. `titleKey` is a `MetadataTitleKey`.
    static func bestMatch(_ games: [Game], for titleKey: String) -> GameMetadata? {
        let named = games.map { (game: $0, name: MetadataTitleKey.make($0.name)) }
        let chosen = named.first { $0.name == titleKey }
            ?? named.first { !$0.name.isEmpty && ($0.name.contains(titleKey) || titleKey.contains($0.name)) }
        return chosen.map { metadata(from: $0.game) }
    }

    static func metadata(from game: Game) -> GameMetadata {
        let genres = (game.genres ?? []).compactMap(\.name).filter { !$0.isEmpty }
        let publisher = (game.involvedCompanies ?? []).first { $0.publisher == true }?.company?.name
        let players = (game.multiplayerModes ?? [])
            .flatMap { [$0.offlinemax, $0.offlinecoopmax] }
            .compactMap { $0 }
            .max()
        let summary = game.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        return GameMetadata(
            year: game.firstReleaseDate.map { year(fromUnixTime: $0) },
            publisher: publisher,
            genre: genres.isEmpty ? nil : genres.joined(separator: ", "),
            summary: summary.flatMap { $0.isEmpty ? nil : String($0.prefix(1200)) },
            players: players.flatMap { $0 > 0 ? $0 : nil }
        )
    }

    private static func year(fromUnixTime time: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return String(calendar.component(.year, from: Date(timeIntervalSince1970: TimeInterval(time))))
    }
}
