import Foundation

/// Quick-search results (the cabinet's Spotlight-style search): games
/// matching the query (`LibrarySearchQuery`: title words plus platform
/// words such as "ps2"), best title matches first.
enum GameSearch {
    /// Ranks title-prefix matches first, then matches at the start of a
    /// later word ("crisis" finds "Time Crisis"), then any other substring
    /// match. Order within a rank is the input order, which is also the
    /// order for a query of platform words only. An empty query finds
    /// nothing.
    static func results(in games: [GameDefinition], query: String, limit: Int) -> [GameDefinition] {
        let parsed = LibrarySearchQuery(query, platformsIn: games)
        guard !parsed.isEmpty, limit > 0 else { return [] }
        let ranked = games
            .filter(parsed.matches)
            .enumerated()
            .map { (offset: $0.offset, game: $0.element, rank: rank(of: $0.element, text: parsed.text)) }
            .sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
        return ranked.prefix(limit).map(\.game)
    }

    /// The best rank among the titles the game is found by.
    private static func rank(of game: GameDefinition, text: String) -> Int {
        LibrarySearchQuery.searchableTitles(of: game).map { rank(of: $0, text: text) }.min() ?? 2
    }

    private static func rank(of title: String, text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var searchStart = title.startIndex
        while let match = title.range(of: text, options: options, range: searchStart..<title.endIndex) {
            if match.lowerBound == title.startIndex {
                return 0
            }
            let previous = title[title.index(before: match.lowerBound)]
            if !previous.isLetter && !previous.isNumber {
                return 1
            }
            searchStart = title.index(after: match.lowerBound)
        }
        return 2
    }
}
