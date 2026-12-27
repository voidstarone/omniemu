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

    // MARK: - Layouts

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
        layouts(for: scope).values.contains { !$0.isEmpty }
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
        case .game(let id, _): stored.games[id] = layouts.isEmpty ? nil : layouts
        }
        file.save(stored)
    }

    private func changes(for scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        layouts(for: scope)[String(player)]?[family.rawValue] ?? [:]
    }

    private func layouts(for scope: PadLayoutScope) -> [String: [String: PadBindings]] {
        switch scope {
        case .console(let key): return stored.consoles[key] ?? [:]
        case .game(let id, _): return stored.games[id] ?? [:]
        }
    }
}
