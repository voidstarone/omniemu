import Foundation

/// IGDB (igdb.com): genre, publisher, year, players and a summary for
/// every platform, matched by title. Asked through OmniEmu's own service,
/// which holds the IGDB credentials, so there is nothing to sign in to.
struct IGDBAgent: InfoAgent {
    let id = "igdb"
    let displayName = "IGDB"
    let client: IGDBQuerying

    /// OmniEmu's console keys -> IGDB platform ids. The service accepts
    /// exactly these ids.
    static let platformIDs: [String: Int] = [
        "arcade": 52, "psx": 7, "ps2": 8, "ps3": 9,
        "snes": 19, "nes": 18, "gb": 33, "gbc": 22, "gba": 24, "n64": 4,
        "genesis": 29, "sms": 64, "gamegear": 35, "segacd": 78, "saturn": 32,
        "pce": 86, "pcenginecd": 150,
        "a2600": 59, "a5200": 66, "a7800": 60, "lynx": 61,
        "ngp": 119, "ngpc": 120,
        "dos": 13,
        "gamecube": 21, "wii": 5,
    ]

    var consoleKeys: [String]? {
        Self.platformIDs.keys.sorted()
    }

    func supports(_ game: GameDefinition) -> Bool {
        Self.platformIDs[game.consoleKey] != nil && !game.isBios && client.isAvailable
    }

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        guard supports(query.game), let platformID = Self.platformIDs[query.game.consoleKey] else { return .notFound }
        return await client.game(titles: query.titles, platformID: platformID)
    }
}
