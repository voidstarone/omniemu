import Foundation
import PlayerControl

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

    func inputs(for input: String) -> [PadInput] {
        bindings[input] ?? []
    }

    /// The gamepad controls among them.
    func controls(for input: String) -> [PadControl] {
        inputs(for: input).compactMap(\.padControl)
    }

    /// The same pad with nothing bound, for the console's usual port while
    /// the pad plays as another device.
    var silenced: PlayerPad {
        PlayerPad(player: player, controllerKey: controllerKey, pad: pad, index: index, nameOrdinal: nameOrdinal, bindings: [:])
    }
}

/// Tells which of a console's controllers a player holds.
@MainActor
protocol ControllerChoosing: AnyObject {
    /// A `ConsoleControllerCatalog` key.
    func controllerKey(of player: Int, in game: GameDefinition) -> String
}

extension ControllerChoosing {
    func controllerKey(of player: Int, in game: GameDefinition) -> String { game.consoleKey }
}

/// Works out who plays with which pad, and how it is laid out, at the
/// moment a game launches.
@MainActor
protocol PadLaunchLayouts: GunLaunchLayouts, ControllerChoosing {
    /// Players whose chosen pad is connected, or may still come
    /// (`PadEmulator.takesPadsLater`). The others are left out: the
    /// emulator's own settings stand for them.
    func players(for game: GameDefinition, emulator: PadEmulator, executable: String) -> [PlayerPad]
    /// Players who chose the console's real controller, connected or not:
    /// the emulator takes one up whenever it turns up.
    func realControllerPlayers(for game: GameDefinition, emulator: PadEmulator) -> [Int]
    /// What the user wants of the console's multitap; nil if never chosen.
    func multitapChoice(for game: GameDefinition) -> MultitapChoice?
    /// The mice players have to themselves, connected or not.
    var mice: [Int: MouseID] { get }
    /// What consoles with a microphone or camera use.
    func captureChoice(_ kind: CaptureKind) -> CaptureChoice
}

extension PadLaunchLayouts {
    func multitapChoice(for game: GameDefinition) -> MultitapChoice? { nil }
    var mice: [Int: MouseID] { [:] }
    func captureChoice(_ kind: CaptureKind) -> CaptureChoice { .automatic }

    /// - Parameter isSupported: whether the game takes a multitap; nil when
    ///   not known.
    func multitap(
        for game: GameDefinition, emulator: PadEmulator, players: [PlayerPad], isSupported: Bool? = nil
    ) -> MultitapState {
        emulator.multitaps[game.consoleKey]?.state(
            choice: multitapChoice(for: game), players: players.map(\.player),
            isSupported: isSupported, isLightGun: game.isLightGun
        ) ?? .usersOwn
    }

    func realControllerPlayers(for game: GameDefinition, emulator: PadEmulator) -> [Int] { [] }
}

@MainActor
final class PadLaunchLayoutsImpl: PadLaunchLayouts {
    private let store: PadLayoutStore
    private let finder: PadFinder

    init(store: PadLayoutStore, finder: PadFinder) {
        self.store = store
        self.finder = finder
    }

    func players(for game: GameDefinition, emulator: PadEmulator, executable: String) -> [PlayerPad] {
        guard store.hasPads || emulator.readsKeyboard, emulator.consoleKeys.contains(game.consoleKey) else { return [] }
        // Listing takes a moment, for nothing when nobody chose a pad.
        let pads = store.hasPads ? finder.pads(seenBy: emulator, executable: executable) : [.keyboard]
        let indexes = pads.assignedPlayerIndexes
        let scope = game.padLayoutScope
        let choices: [(player: Int, pad: PadReference)] =
            (1...emulator.playerCount).compactMap { player in
                let key = store.controllerKey(for: scope, player: player, emulator: emulator)
                guard let pad = pad(of: player, playing: key, in: game, emulator: emulator), emulator.takes(pad, asController: key) else { return nil }
                return (player, pad)
            }
        let matched = Self.match(choices, to: pads)
        let away = choices.filter { choice in
            emulator.takesPadsLater && choice.pad.isGamepad && !matched.contains { $0.player == choice.player }
        }
        let found = matched.map { ($0.player, pads[$0.position], indexes[$0.position], pads[...$0.position]) }
            + away.map { ($0.player, ConnectedPad(away: $0.pad), -1, []) }
        return found.sorted { $0.0 < $1.0 }.map { player, pad, index, before in
            let controllerKey = store.controllerKey(for: scope, player: player, emulator: emulator)
            let bindings = store.bindings(for: scope.playedWith(controllerKey), player: player, kind: pad.reference.kind)
            return PlayerPad(
                player: player,
                controllerKey: controllerKey,
                pad: pad,
                index: index,
                nameOrdinal: max(before.filter { $0.isGamepad && $0.name == pad.name }.count, 1),
                bindings: pad.isWiiRemote ? SDLWiiRemote.gamepadBindings(bindings) : bindings
            )
        }
    }

    func realControllerPlayers(for game: GameDefinition, emulator: PadEmulator) -> [Int] {
        let scope = game.padLayoutScope
        return (1...emulator.playerCount).filter { player in
            let key = store.controllerKey(for: scope, player: player)
            guard let real = emulator.realControllers[key] else { return false }
            return store.pad(forPlayer: player, playing: key) == real.reference
        }
    }

    var mice: [Int: MouseID] { store.mice }
    func captureChoice(_ kind: CaptureKind) -> CaptureChoice { store.captureChoice(kind) }

    func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout] {
        store.gunLayouts(of: gunKey, for: game)
    }

    func controllerKey(of player: Int, in game: GameDefinition) -> String {
        store.controllerKey(for: game.padLayoutScope, player: player)
    }

    func multitapChoice(for game: GameDefinition) -> MultitapChoice? {
        store.multitap(for: game.padLayoutScope)
    }

    /// Guns move the pointer too, so where they play the mouse gives way to
    /// the player's gamepad.
    private func pad(of player: Int, playing key: String, in game: GameDefinition, emulator: PadEmulator) -> PadReference? {
        let pad = store.pad(forPlayer: player, playing: key, emulator: emulator)
        return pad?.isMouse == true && game.isLightGun ? store.pad(forPlayer: player) : pad
    }

    /// Pairs players with positions in `pads`: exact pads first, then any
    /// unclaimed pad of the same model (a replacement, or one without a
    /// serial number).
    static func match(_ choices: [(player: Int, pad: PadReference)], to pads: [ConnectedPad]) -> [(player: Int, position: Int)] {
        var free = pads.indices.filter { pads[$0].isPlayable }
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
            NSLog("OmniEmu: player %d's pad is not connected: %@", choice.player, choice.pad.name)
        }
        return found.sorted { $0.player < $1.player }
    }
}
