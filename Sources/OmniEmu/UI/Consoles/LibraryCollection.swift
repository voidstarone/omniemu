import Foundation

/// One entry of the console list: a console, or games gathered from all of
/// them.
enum LibraryCollection: Hashable, Sendable {
    case allGames
    case recentlyPlayed
    case favorites
    case console(String)

    static let recentLimit = 50
    private static let consolePrefix = "console:"

    /// Kept between launches: do not rename.
    var id: String {
        switch self {
        case .allGames: "all"
        case .recentlyPlayed: "recent"
        case .favorites: "favorites"
        case .console(let key): Self.consolePrefix + key
        }
    }

    init?(id: String) {
        if id.hasPrefix(Self.consolePrefix) {
            self = .console(String(id.dropFirst(Self.consolePrefix.count)))
        } else if let gathered = [Self.allGames, .recentlyPlayed, .favorites].first(where: { $0.id == id }) {
            self = gathered
        } else {
            return nil
        }
    }

    var consoleKey: String? {
        if case .console(let key) = self { key } else { nil }
    }

    func filter(search: String) -> FilterState {
        FilterState(favoritesOnly: self == .favorites, search: search, consoles: Set([consoleKey].compactMap { $0 }))
    }

    /// `games`, which passed the filter, as the collection shows them.
    func arrange(_ games: [GameDefinition], lastPlayed: [String: Date]) -> [GameDefinition] {
        guard self == .recentlyPlayed else { return games }
        return games
            .compactMap { game in lastPlayed[game.id].map { (game: game, date: $0) } }
            .sorted { $0.date > $1.date }
            .prefix(Self.recentLimit)
            .map(\.game)
    }
}

/// What the console list shows, from top to bottom.
struct ConsoleList: Equatable {
    struct Item: Equatable {
        let collection: LibraryCollection
        let title: String
        /// Nil where a number would tell nothing.
        var count: Int?
    }

    enum Row: Equatable {
        case header(String)
        case item(Item)

        var item: Item? {
            if case .item(let item) = self { item } else { nil }
        }
    }

    let rows: [Row]

    /// - Parameters:
    ///   - listed: The library's consoles, with how many games each has.
    ///   - supported: Consoles listed even without games.
    init(listed: [FilterFacet.Option], supported: [ConsoleCatalog.Console], names: ConsoleNames) {
        let known = Set(listed.map(\.id))
        let consoles = listed.map { Item(collection: .console($0.id), title: $0.title, count: $0.count) }
            + supported.filter { !known.contains($0.key) }.map {
                Item(collection: .console($0.key), title: names.name(of: $0), count: 0)
            }
        rows = [.header(String(localized: "Consoles"))]
            + consoles.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map(Row.item)
            + [
                .header(String(localized: "Collections")),
                .item(Item(collection: .allGames, title: String(localized: "All Games"), count: listed.reduce(0) { $0 + $1.count })),
                .item(Item(collection: .recentlyPlayed, title: String(localized: "Recently Played"))),
                .item(Item(collection: .favorites, title: String(localized: "Favorites"))),
            ]
    }

    func row(of collection: LibraryCollection) -> Int? {
        rows.firstIndex { $0.item?.collection == collection }
    }

    func item(_ collection: LibraryCollection) -> Item? {
        row(of: collection).flatMap { rows[$0].item }
    }
}
