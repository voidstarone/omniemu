import CryptoKit
import Foundation

/// The Home view's shelves as the TV app shows them.
struct TVLibrary {
    let shelves: [HomeShelf]
    private let lastPlayed: [String: Date]

    /// - Parameter games: those that can be played on the TV.
    init(games: [GameDefinition], lastPlayed: [String: Date]) {
        shelves = HomeShelf.shelves(for: games, lastPlayed: lastPlayed)
        self.lastPlayed = lastPlayed
    }

    /// Names a game in an address, whatever its id is made of.
    static func token(of gameID: String) -> String {
        SHA256.hash(data: Data(gameID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    var lines: [[String]] {
        [["omniemu", TVMac.format]] + shelves.flatMap { shelf in
            [["shelf", shelf.style == .recent ? "recent" : "covers", shelf.title]] + shelf.games.map { game in
                let marks = (game.isLightGun ? "g" : "") + (game.isFavorite ? "f" : "")
                return ["game", Self.token(of: game.id), marks, game.displayTitle, game.year ?? ""]
            }
        }
    }

    /// Changes with anything the TV shows. Playing a game again changes only
    /// when that was.
    var revision: String {
        let recent = shelves.first { $0.style == .recent }?.games.compactMap { lastPlayed[$0.id]?.description } ?? []
        return Self.token(of: TVLines.text(lines + [recent]))
    }
}

/// What a game's page on the TV says.
enum TVGamePage {
    static func lines(for game: GameDefinition, summary: String?, continues: (GameDefinition) -> Bool) -> [[String]] {
        let facts = GamePageFacts.columns(for: game).enumerated().flatMap { column, facts in
            facts.map { ["fact", String(column), $0] }
        }
        let play = continues(game) ? String(localized: "Continue") : String(localized: "Play")
        let playLinked = game.linkedVariant.map {
            continues($0) ? String(localized: "Continue with 2 Players") : String(localized: "2 Players")
        }
        return [play, playLinked].compactMap { $0 }.map { ["button", $0] }
            + facts + (summary.map { [["summary", $0]] } ?? [])
    }
}
