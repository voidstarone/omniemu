import Foundation

/// Sees to it that a game lists once, although several emulators found its
/// file: under the emulator that runs its console, or where the user put it.
enum SingleListing {
    struct Result: Equatable {
        let games: [GameDefinition]
        /// Where what was saved for the listings left out belongs now.
        let moves: [GameDataMove]
    }

    private struct File: Hashable {
        let consoleKey: String
        let path: String
    }

    /// - Parameter runner: the emulator that runs a console.
    static func of(_ games: [GameDefinition], runner: (_ consoleKey: String) -> String?) -> Result {
        let runners = Set(games.map(\.consoleKey)).reduce(into: [:]) { $0[$1] = runner($1) }
        // A game the user dragged in stays with the emulator it is in.
        var owners: [File: GameDefinition] = [:]
        for rule in [{ $0.isManual }, { runners[$0.consoleKey] == $0.emulatorID }] as [(GameDefinition) -> Bool] {
            for game in games where rule(game) {
                for file in files(of: game) where owners[file] == nil { owners[file] = game }
            }
        }
        var moves: [GameDataMove] = []
        let listed = games.filter { game in
            let others = files(of: game).map { owners[$0] }
            guard let owner = others.first ?? nil, owner.emulatorID != game.emulatorID,
                  others.allSatisfy({ $0 != nil && $0?.emulatorID != game.emulatorID }) else { return true }
            if !owner.isManual {
                moves.append(GameDataMove(
                    from: GameIdentity(emulatorID: game.emulatorID, shortName: game.shortName),
                    to: GameIdentity(emulatorID: owner.emulatorID, shortName: owner.shortName)
                ))
            }
            return false
        }
        return Result(games: listed, moves: moves)
    }

    private static func files(of game: GameDefinition) -> [File] {
        game.mediaChoices.map { File(consoleKey: game.consoleKey, path: archive(of: $0.url.path)) }
    }

    /// RetroArch names the file inside an archive: "/games/a.zip#a.nes".
    private static func archive(of path: String) -> String {
        guard let end = path.range(of: #"\.(zip|7z)(?=#)"#, options: [.regularExpression, .caseInsensitive])?.upperBound else { return path }
        return String(path[..<end])
    }
}
