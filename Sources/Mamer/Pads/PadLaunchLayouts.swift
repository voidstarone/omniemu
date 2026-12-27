import Foundation

/// One player's pad and layout for the game being launched.
struct PlayerPad: Equatable, Sendable {
    let player: Int
    /// The console controller the pad stands in for
    /// (`ConsoleControllerCatalog`).
    let controllerKey: String
    let pad: ConnectedPad
    /// Player number the emulator gives the pad when it numbers pads
    /// itself.
    var index: Int
    /// Which of the pads with the same name this is, counted from 1.
    let nameOrdinal: Int
    let bindings: PadBindings

    func controls(for input: String) -> [PadControl] {
        bindings[input] ?? []
    }
}

/// Works out who plays with which pad, and how it is laid out, at the
/// moment a game launches.
@MainActor
protocol PadLaunchLayouts: AnyObject {
    /// Players whose chosen pad is connected. Players without one are
    /// left out: the emulator's own settings stand for them.
    func players(for game: GameDefinition, emulator: PadEmulator, executable: String) -> [PlayerPad]
}

@MainActor
final class PadLaunchLayoutsImpl: PadLaunchLayouts {
    private let store: PadLayoutStore
    private let finder: PadFinder

    init(store: PadLayoutStore, finder: PadFinder = PadFinderImpl()) {
        self.store = store
        self.finder = finder
    }

    func players(for game: GameDefinition, emulator: PadEmulator, executable: String) -> [PlayerPad] {
        guard store.hasPads, emulator.consoleKeys.contains(game.consoleKey) else { return [] }
        let pads = finder.pads(seenBy: emulator, executable: executable)
        let indexes = pads.assignedPlayerIndexes
        let scope = PadLayoutScope.game(id: game.id, consoleKey: game.consoleKey)
        return Self.match(
            (1...emulator.playerCount).compactMap { player in store.pad(forPlayer: player).map { (player, $0) } },
            to: pads
        ).map { player, position in
            let pad = pads[position]
            let controllerKey = store.controllerKey(for: scope, player: player)
            return PlayerPad(
                player: player,
                controllerKey: controllerKey,
                pad: pad,
                index: indexes[position],
                nameOrdinal: pads[...position].filter { $0.isGamepad && $0.name == pad.name }.count,
                bindings: store.bindings(for: scope.playedWith(controllerKey), player: player, family: pad.reference.family)
            )
        }
    }

    /// Pairs players with positions in `pads`: exact pads first, then any
    /// unclaimed pad of the same model (a replacement, or one without a
    /// serial number).
    static func match(_ choices: [(player: Int, pad: PadReference)], to pads: [ConnectedPad]) -> [(player: Int, position: Int)] {
        var free = pads.indices.filter { pads[$0].isGamepad && !pads[$0].isGun }
        var found: [(player: Int, position: Int)] = []
        let rules: [(PadReference, PadReference) -> Bool] = [
            { $0.isSamePad(as: $1) }, { $0.isSameModel(as: $1) },
        ]
        for rule in rules {
            for choice in choices where !found.contains(where: { $0.player == choice.player }) {
                guard let spot = free.firstIndex(where: { rule(pads[$0].reference, choice.pad) }) else { continue }
                found.append((choice.player, free.remove(at: spot)))
            }
        }
        for choice in choices where !found.contains(where: { $0.player == choice.player }) {
            NSLog("Mamer: player %d's pad is not connected: %@", choice.player, choice.pad.name)
        }
        return found.sorted { $0.player < $1.player }
    }
}
