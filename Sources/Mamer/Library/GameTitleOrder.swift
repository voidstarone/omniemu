import Foundation

/// The library's title order: by `GameDefinition.sortTitle`, compared the
/// way the Finder sorts names (case-insensitive, numbers by value, so
/// "Street Fighter 2" comes before "Street Fighter 10"). Games sorting the
/// same keep a stable order by id.
enum GameTitleOrder {
    static func areInIncreasingOrder(_ lhs: GameDefinition, _ rhs: GameDefinition) -> Bool {
        switch lhs.sortTitle.localizedStandardCompare(rhs.sortTitle) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs.id < rhs.id
        }
    }

    /// `games` in title order.
    static func sorted(_ games: [GameDefinition]) -> [GameDefinition] {
        isSorted(games) ? games : games.sorted(by: areInIncreasingOrder)
    }

    static func isSorted(_ games: [GameDefinition]) -> Bool {
        zip(games, games.dropFirst()).allSatisfy { !areInIncreasingOrder($1, $0) }
    }

    /// `games` in title order, given that the games without a custom title
    /// or sort title are already in order among themselves (the library's
    /// stored order). Only the retitled games are sorted, then merged in,
    /// so a Get Info edit does not re-sort the whole library.
    static func placingRetitled(_ games: [GameDefinition]) -> [GameDefinition] {
        let retitled = games.filter(\.hasCustomTitleOrder).sorted(by: areInIncreasingOrder)
        guard !retitled.isEmpty else { return games }
        var result: [GameDefinition] = []
        result.reserveCapacity(games.count)
        var next = retitled.startIndex
        for game in games where !game.hasCustomTitleOrder {
            while next < retitled.endIndex, areInIncreasingOrder(retitled[next], game) {
                result.append(retitled[next])
                next += 1
            }
            result.append(game)
        }
        result.append(contentsOf: retitled[next...])
        return result
    }
}
