import Foundation
import PlayerControl

/// What a layout applies to. Game layouts hold only what differs from
/// their system's, so later system changes still reach the game.
enum PadLayoutScope: Equatable, Sendable {
    case console(key: String)
    /// - Parameter usualController: the console controller the game was made
    ///   for (`ConsoleControllerCatalog` key), where that is not the
    ///   console's usual one.
    case game(id: String, consoleKey: String, usualController: String? = nil)

    var consoleKey: String {
        switch self {
        case .console(let key), .game(_, let key, _): return key
        }
    }

    /// The same scope for one of its console's controllers.
    func playedWith(_ controllerKey: String) -> PadLayoutScope {
        switch self {
        case .console: return .console(key: controllerKey)
        case .game(let id, _, _): return .game(id: id, consoleKey: controllerKey)
        }
    }

    /// What the scope is saved under. The usual controller's layouts go by
    /// the game's own id.
    fileprivate var id: String {
        switch self {
        case .console(let key): return key
        case .game(let id, let key, _): return ConsoleControllerCatalog.isAlternative(key) ? "\(id)/\(key)" : id
        }
    }
}

/// Remembers which pad each player uses and how every kind of pad is laid
/// out per system and per game, as JSON in Application Support. Shared by
/// the editors and the launch code, so an edit reaches the next launch.
@MainActor
final class PadLayoutStore {
    private struct Stored: Codable, Equatable {
        /// Keyed by player number.
        var pads: [String: PadReference] = [:]
        /// Console key, then player, then kind of pad (`PadKind.layoutKey`).
        var consoles: [String: [String: [String: PadBindings]]] = [:]
        /// Game id, then player, then kind of pad (`PadKind.layoutKey`).
        var games: [String: [String: [String: PadBindings]]] = [:]
        /// Console key or game id, then player: the console controller
        /// they play with, where it is not the inherited one. Optional
        /// because files written before it existed lack it.
        var controllers: [String: [String: String]]?
        /// Console controller, then player: a wheel, other joystick or
        /// mouse that stands in for that controller only. Optional like `controllers`.
        var joysticks: [String: [String: PadReference]]?
        /// Console key or game id: whether its multitap is used, where that
        /// is not inherited. Optional like `controllers`.
        var multitaps: [String: MultitapChoice]?
        /// By player: the mouse they have to themselves. Optional like
        /// `controllers`.
        var mice: [String: ConnectedMouse]?
        /// By `CaptureKind`. Optional like `controllers`.
        var capture: [String: CaptureChoice]?
    }

    private let file: JSONFileStore<Stored>
    private var stored: Stored

    init(paths: AppPaths, fs: FileSystem) {
        file = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("pad-layouts.json"),
            fs: fs,
            label: "PadLayoutStore"
        )
        stored = file.load() ?? Stored()
    }

    // MARK: - Pads

    /// The gamepad a player chose; nil leaves the player to the emulator's
    /// own settings.
    func pad(forPlayer player: Int) -> PadReference? {
        stored.pads[String(player)]
    }

    /// The device a player uses for one console controller: the other device
    /// chosen for it, else their gamepad.
    func pad(forPlayer player: Int, playing controllerKey: String) -> PadReference? {
        stored.joysticks?[controllerKey]?[String(player)] ?? pad(forPlayer: player)
    }

    var hasPads: Bool { !stored.pads.isEmpty || stored.joysticks != nil }

    /// A pad belongs to one player: choosing it takes it from any other.
    /// Pads without a serial number cannot be told apart, so two players
    /// may each choose "one of those".
    func setPad(_ pad: PadReference?, forPlayer player: Int) {
        if let pad, pad.serial != nil {
            stored.pads = stored.pads.filter { !$0.value.isSamePad(as: pad) }
        }
        stored.pads[String(player)] = pad
        file.save(stored)
    }

    /// Chooses the device for one console controller. A gamepad does for
    /// all of them; a wheel or the mouse only for this one, so the player
    /// keeps their gamepad for other games.
    func setPad(_ pad: PadReference?, forPlayer player: Int, playing controllerKey: String) {
        let joystick = pad.flatMap { $0.isGamepad ? nil : $0 }
        var joysticks = stored.joysticks ?? [:]
        if let joystick, joystick.serial != nil {
            joysticks[controllerKey] = joysticks[controllerKey]?.filter { !$0.value.isSamePad(as: joystick) }
        }
        joysticks[controllerKey, default: [:]][String(player)] = joystick
        joysticks = joysticks.filter { !$0.value.isEmpty }
        stored.joysticks = joysticks.isEmpty ? nil : joysticks
        if joystick == nil {
            setPad(pad, forPlayer: player)
        } else {
            file.save(stored)
        }
    }

    // MARK: - Mice

    /// The mouse a player has to themselves; nil for all that are left.
    func mouse(forPlayer player: Int) -> ConnectedMouse? { stored.mice?[String(player)] }

    /// By player.
    var mice: [Int: MouseID] {
        (stored.mice ?? [:]).reduce(into: [:]) { mice, entry in
            if let player = Int(entry.key) { mice[player] = entry.value.id }
        }
    }

    /// One mouse is one player's: choosing it takes it from any other.
    func setMouse(_ mouse: ConnectedMouse?, forPlayer player: Int) {
        var mice = (stored.mice ?? [:]).filter { $0.value.id != mouse?.id }
        mice[String(player)] = mouse
        stored.mice = mice.isEmpty ? nil : mice
        file.save(stored)
    }

    // MARK: - Microphone and camera

    /// What consoles with one use.
    func captureChoice(_ kind: CaptureKind) -> CaptureChoice { stored.capture?[kind.rawValue] ?? .automatic }

    func setCaptureChoice(_ choice: CaptureChoice, for kind: CaptureKind) {
        var capture = stored.capture ?? [:]
        capture[kind.rawValue] = choice == .automatic ? nil : choice
        stored.capture = capture.isEmpty ? nil : capture
        file.save(stored)
    }

    // MARK: - Console controllers

    /// Which of the console's controllers a player plays with: the usual
    /// one, unless the system or the game says otherwise.
    func controllerKey(for scope: PadLayoutScope, player: Int) -> String {
        chosenControllerKey(for: scope, player: player) ?? inheritedControllerKey(by: scope, player: player)
    }

    private func chosenControllerKey(for scope: PadLayoutScope, player: Int) -> String? {
        let known = ConsoleControllerCatalog.controllerKeys(forConsoleKey: scope.consoleKey)
        return stored.controllers?[scope.id]?[String(player)].flatMap { known.contains($0) ? $0 : nil }
    }

    /// What someone chose for the whole system comes before what the game was
    /// made for.
    func inheritedControllerKey(by scope: PadLayoutScope, player: Int) -> String {
        switch scope {
        case .console(let key): return key
        case .game(_, let key, let usual):
            return chosenControllerKey(for: .console(key: key), player: player) ?? usual ?? key
        }
    }

    func setControllerKey(_ key: String, for scope: PadLayoutScope, player: Int) {
        let own = key == inheritedControllerKey(by: scope, player: player) ? nil : key
        guard own != stored.controllers?[scope.id]?[String(player)] else { return }
        var controllers = stored.controllers ?? [:]
        controllers[scope.id, default: [:]][String(player)] = own
        controllers = controllers.filter { !$0.value.isEmpty }
        stored.controllers = controllers.isEmpty ? nil : controllers
        file.save(stored)
    }

    // MARK: - Multitaps

    /// The choice in force; nil when neither the game nor the system has one.
    func multitap(for scope: PadLayoutScope) -> MultitapChoice? {
        stored.multitaps?[scope.id] ?? inheritedMultitap(by: scope)
    }

    private func inheritedMultitap(by scope: PadLayoutScope) -> MultitapChoice? {
        switch scope {
        case .console: return nil
        case .game(_, let key, _): return multitap(for: .console(key: key))
        }
    }

    func setMultitap(_ choice: MultitapChoice, for scope: PadLayoutScope) {
        var multitaps = stored.multitaps ?? [:]
        multitaps[scope.id] = choice == inheritedMultitap(by: scope) ? nil : choice
        stored.multitaps = multitaps.isEmpty ? nil : multitaps
        file.save(stored)
    }

    // MARK: - Layouts
    // Each console controller has a layout of its own: pass the scope's
    // `playedWith` the controller.

    /// The full layout in force: defaults, then system, then game.
    func bindings(for scope: PadLayoutScope, player: Int, kind: PadKind) -> PadBindings {
        inherited(by: scope, player: player, kind: kind)
            .merging(changes(for: scope, player: player, kind: kind)) { _, own in own }
    }

    /// The layout `scope` starts from before its own changes.
    func inherited(by scope: PadLayoutScope, player: Int, kind: PadKind) -> PadBindings {
        switch scope {
        case .console(let key):
            return ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: kind)
        case .game(_, let key, _):
            return bindings(for: .console(key: key), player: player, kind: kind)
        }
    }

    /// Whether `scope` changes anything of its own for any player.
    func hasChanges(for scope: PadLayoutScope) -> Bool {
        stored.controllers?[scope.id] != nil || stored.multitaps?[scope.id] != nil
            || (ConsoleControllerCatalog.controllerKeys(forConsoleKey: scope.consoleKey)
                + ConsoleGunCatalog.keys(forConsoleKey: scope.consoleKey)).contains {
                !layouts(for: scope.playedWith($0)).isEmpty
            }
    }

    /// Saves a full layout as its differences from the inherited one.
    func setBindings(_ bindings: PadBindings, for scope: PadLayoutScope, player: Int, kind: PadKind) {
        let inherited = inherited(by: scope, player: player, kind: kind)
        let changes = bindings.filter { $0.value != inherited[$0.key] }
        var layouts = layouts(for: scope)
        layouts[String(player), default: [:]][kind.layoutKey] = changes.isEmpty ? nil : changes
        layouts = layouts.filter { !$0.value.isEmpty }
        switch scope {
        case .console(let key): stored.consoles[key] = layouts.isEmpty ? nil : layouts
        case .game: stored.games[scope.id] = layouts.isEmpty ? nil : layouts
        }
        file.save(stored)
    }

    private func changes(for scope: PadLayoutScope, player: Int, kind: PadKind) -> PadBindings {
        layouts(for: scope)[String(player)]?[kind.layoutKey] ?? [:]
    }

    private func layouts(for scope: PadLayoutScope) -> [String: [String: PadBindings]] {
        switch scope {
        case .console(let key): return stored.consoles[key] ?? [:]
        case .game: return stored.games[scope.id] ?? [:]
        }
    }
}

extension PadLayoutStore: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        let old = stored
        // Alternative controllers' layouts go by the game's id and theirs.
        let suffixes = [""] + Set(old.games.keys.compactMap { $0.split(separator: "/").last.map(String.init) })
            .filter(ConsoleControllerCatalog.isAlternative).map { "/\($0)" }
        for suffix in suffixes {
            let moves = moves.map { move in
                GameDataMove(
                    from: GameIdentity(emulatorID: move.from.emulatorID, shortName: move.from.shortName + suffix),
                    to: GameIdentity(emulatorID: move.to.emulatorID, shortName: move.to.shortName + suffix)
                )
            }
            _ = stored.games.carry(moves)
            _ = stored.controllers?.carry(moves)
            _ = stored.multitaps?.carry(moves)
        }
        if stored != old { file.save(stored) }
    }
}
