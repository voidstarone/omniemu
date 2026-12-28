import Foundation

/// LaunchBox Games Database: genre, publisher, year, players and an
/// overview for console and arcade games, matched by title.
struct LaunchBoxAgent: InfoAgent {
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
}
