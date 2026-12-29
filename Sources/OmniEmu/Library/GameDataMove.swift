import Foundation

/// How stores tell one emulator's listing of a game from another's.
struct GameIdentity: Hashable, Sendable {
    let emulatorID: String
    let shortName: String

    /// `GameDefinition.id` of a scanned game.
    var id: String { "\(emulatorID):\(shortName)" }
}

extension GameIdentity {
    init(of game: GameDefinition) {
        self.init(emulatorID: game.emulatorID, shortName: game.shortName)
    }
}

/// A game that now runs in another emulator than its saved data says.
struct GameDataMove: Equatable, Sendable {
    let from: GameIdentity
    let to: GameIdentity
}

/// Holds something the user or the sources said about single games.
@MainActor
protocol GameDataCarrying: AnyObject {
    /// Moves what is stored for each `from` to its `to`, unless that has
    /// something of its own already.
    func carry(_ moves: [GameDataMove])
}

/// Finds under which names other emulators would have listed the games, so
/// favorites, matches and artwork follow a console to its new emulator.
enum GameDataMoves {
    /// Moves for `games`, leaving alone what the library still lists.
    static func into(_ games: [GameDefinition], backends: [EmulatorBackend] = EmulatorBackend.all) -> [GameDataMove] {
        let listed = Set(games.map(\.id))
        var emulatorIDs: [String: [String]] = [:]
        return games.filter { !$0.isManual && !$0.isBios }.flatMap { game -> [GameDataMove] in
            let others = emulatorIDs[game.consoleKey] ?? backends.filter { $0.canRun(game.consoleKey) }.map(\.id)
            emulatorIDs[game.consoleKey] = others
            let to = GameIdentity(emulatorID: game.emulatorID, shortName: game.shortName)
            // Emulators of several consoles put the console before the name.
            let prefix = "\(game.consoleKey)/"
            let plain = game.shortName.hasPrefix(prefix) ? String(game.shortName.dropFirst(prefix.count)) : game.shortName
            return others.filter { $0 != game.emulatorID }.flatMap { id in
                [plain, prefix + plain].map { GameIdentity(emulatorID: id, shortName: $0) }
            }
            .filter { !listed.contains($0.id) }
            .map { GameDataMove(from: $0, to: to) }
        }
    }
}

extension Dictionary where Key == String {
    /// Rekeys the moved games' values; false when there was nothing to move.
    mutating func carry(_ moves: [GameDataMove]) -> Bool {
        var changed = false
        for move in moves where self[move.to.id] == nil {
            guard let value = removeValue(forKey: move.from.id) else { continue }
            self[move.to.id] = value
            changed = true
        }
        return changed
    }
}
