import Foundation

/// One row of games on the Home view.
struct HomeShelf: Identifiable, Equatable {
    enum Style: Equatable {
        /// Covers, as they would stand on a shelf.
        case covers
        /// Wide cards with a picture of the game and when it was played.
        case recent
    }

    static let recentID = "recent"
    static let recentLimit = 20

    let id: String
    let title: String
    let style: Style
    let games: [GameDefinition]
    /// Nil for a shelf of several consoles' games.
    var console: ConsoleCatalog.Console?

    /// The built-in player runs some of its games, or could run the first.
    var needsPlayer: Bool { console != nil && (games.isEmpty || games.contains { $0.emulatorID == BackendID.libretro }) }

    /// The games played last, then every console, oldest first like the
    /// sidebar. `games` keep their order within a console. Consoles without
    /// games come last, so that they are not in the way of the others.
    static func shelves(
        for games: [GameDefinition], lastPlayed: [String: Date], emptyConsoles: [ConsoleCatalog.Console] = []
    ) -> [HomeShelf] {
        let recent = games
            .compactMap { game in lastPlayed[game.id].map { (game: game, date: $0) } }
            .sorted { $0.date > $1.date }
            .prefix(recentLimit)
            .map(\.game)
        let byConsole = Dictionary(grouping: games, by: \.consoleKey)
        var seen: Set<String> = []
        let keys = games.map(\.consoleKey).filter { seen.insert($0).inserted }
        let consoles = ConsoleCatalog.oldestFirst(keys, key: { $0 }).compactMap { key -> HomeShelf? in
            guard let games = byConsole[key], let first = games.first else { return nil }
            return HomeShelf(id: "console:\(key)", title: first.consoleTitle, style: .covers, games: games, console: ConsoleCatalog.Console(key: key, title: first.consoleTitle))
        } + ConsoleCatalog.oldestFirst(emptyConsoles.filter { byConsole[$0.key] == nil }, key: \.key).map {
            HomeShelf(id: "console:\($0.key)", title: $0.title, style: .covers, games: [], console: $0)
        }
        guard !recent.isEmpty else { return consoles }
        return [HomeShelf(id: recentID, title: String(localized: "Continue Playing"), style: .recent, games: recent)] + consoles
    }
}
