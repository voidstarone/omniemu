import Foundation

/// LaunchBox Games Database: genre, publisher, year, players and an
/// overview for console and arcade games, and their boxes, flyers,
/// screens and backgrounds, matched by title.
struct LaunchBoxAgent: ArtworkAgent, InfoAgent {
    static let agentID = "launchbox"
    let id = LaunchBoxAgent.agentID
    let displayName = "LaunchBox Games Database"
    let database: LaunchBoxLookup

    var consoleKeys: [String]? {
        LaunchBoxPlatforms.byConsoleKey.keys.sorted()
    }

    func supports(_ game: GameDefinition) -> Bool {
        LaunchBoxPlatforms.byConsoleKey[game.consoleKey] != nil && !game.isBios
    }

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        guard supports(query.game), !query.titles.isEmpty else { return .notFound }
        return await database.metadata(consoleKey: query.game.consoleKey, titles: query.titles)
    }

    /// The game's own market first within each kind.
    func artworkCandidates(for query: AgentQuery) async -> [ArtworkCandidate] {
        guard supports(query.game), !query.titles.isEmpty,
              case .found(let pictures) = await database.pictures(consoleKey: query.game.consoleKey, titles: query.titles)
        else { return [] }
        return BoxScanChoice.inOrder(pictures, for: query, region: \.region).compactMap { picture in
            LaunchBoxImages.url(named: picture.file).map { ArtworkCandidate(kind: picture.kind, url: $0, region: picture.region) }
        }
    }
}
