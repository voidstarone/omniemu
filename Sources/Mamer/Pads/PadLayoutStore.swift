import Foundation

/// What a layout applies to. Game layouts hold only what differs from
/// their system's, so later system changes still reach the game.
enum PadLayoutScope: Equatable, Sendable {
    case console(key: String)
    case game(id: String, consoleKey: String)

    var consoleKey: String {
        switch self {
        case .console(let key), .game(_, let key): return key
        }
    }

    /// The same scope for one of its console's controllers.
    func playedWith(_ controllerKey: String) -> PadLayoutScope {
        switch self {
        case .console: return .console(key: controllerKey)
        case .game(let id, _): return .game(id: id, consoleKey: controllerKey)
        }
    }

    /// What the scope is saved under. The usual controller's layouts go by
    /// the game's own id.
    fileprivate var id: String {
        switch self {
        case .console(let key): return key
        case .game(let id, let key): return ConsoleControllerCatalog.isAlternative(key) ? "\(id)/\(key)" : id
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
        /// Console key, then player, then pad family.
        var consoles: [String: [String: [String: PadBindings]]] = [:]
        /// Game id, then player, then pad family.
        var games: [String: [String: [String: PadBindings]]] = [:]
        /// Console key or game id, then player: the console controller
        /// they play with, where it is not the inherited one. Optional
        /// because files written before it existed lack it.
        var controllers: [String: [String: String]]?
    }

    private let file: JSONFileStore<Stored>
    private var stored: Stored

    init(paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        file = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("pad-layouts.json"),
            fs: fs,
            label: "PadLayoutStore"
        )
        stored = file.load() ?? Stored()
    }

    // MARK: - Pads

    /// The pad a player chose; nil leaves the player to the emulator's
    /// own settings.
    func pad(forPlayer player: Int) -> PadReference? {
        stored.pads[String(player)]
    }

    var hasPads: Bool { !stored.pads.isEmpty }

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

    // MARK: - Console controllers

    /// Which of the console's controllers a player plays with: the usual
    /// one, unless the system or the game says otherwise.
    func controllerKey(for scope: PadLayoutScope, player: Int) -> String {
        let own = stored.controllers?[scope.id]?[String(player)]
        let known = ConsoleControllerCatalog.controllerKeys(forConsoleKey: scope.consoleKey)
        return own.flatMap { known.contains($0) ? $0 : nil } ?? inheritedControllerKey(by: scope, player: player)
    }

    func inheritedControllerKey(by scope: PadLayoutScope, player: Int) -> String {
        switch scope {
        case .console(let key): return key
        case .game(_, let key): return controllerKey(for: .console(key: key), player: player)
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

    // MARK: - Layouts
    // Each console controller has a layout of its own: pass the scope's
    // `playedWith` the controller.

    /// The full layout in force: defaults, then system, then game.
    func bindings(for scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        inherited(by: scope, player: player, family: family)
            .merging(changes(for: scope, player: player, family: family)) { _, own in own }
    }

    /// The layout `scope` starts from before its own changes.
    func inherited(by scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        switch scope {
        case .console(let key):
            return ConsoleInputCatalog.defaultBindings(forConsoleKey: key)
        case .game(_, let key):
            return bindings(for: .console(key: key), player: player, family: family)
        }
    }

    /// Whether `scope` changes anything of its own for any player.
    func hasChanges(for scope: PadLayoutScope) -> Bool {
        stored.controllers?[scope.id] != nil
            || ConsoleControllerCatalog.controllerKeys(forConsoleKey: scope.consoleKey).contains {
                !layouts(for: scope.playedWith($0)).isEmpty
            }
    }

    /// Saves a full layout as its differences from the inherited one.
    func setBindings(_ bindings: PadBindings, for scope: PadLayoutScope, player: Int, family: PadFamily) {
        let inherited = inherited(by: scope, player: player, family: family)
        let changes = bindings.filter { $0.value != inherited[$0.key] }
        var layouts = layouts(for: scope)
        layouts[String(player), default: [:]][family.rawValue] = changes.isEmpty ? nil : changes
        layouts = layouts.filter { !$0.value.isEmpty }
        switch scope {
        case .console(let key): stored.consoles[key] = layouts.isEmpty ? nil : layouts
        case .game: stored.games[scope.id] = layouts.isEmpty ? nil : layouts
        }
        file.save(stored)
    }

    private func changes(for scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        layouts(for: scope)[String(player)]?[family.rawValue] ?? [:]
    }

    private func layouts(for scope: PadLayoutScope) -> [String: [String: PadBindings]] {
        switch scope {
        case .console(let key): return stored.consoles[key] ?? [:]
        case .game: return stored.games[scope.id] ?? [:]
        }
    }
}
