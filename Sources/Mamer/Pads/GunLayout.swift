import Foundation

/// What one player's gun does while it stands in for a console's gun.
struct GunLayout: Equatable, Sendable {
    /// Input ids of `ConsoleGunCatalog` to the player's gun's buttons.
    let bindings: PadBindings

    init(bindings: PadBindings) {
        self.bindings = bindings
    }

    /// The layout nobody changed.
    static func standard(_ gunKey: String) -> GunLayout {
        GunLayout(bindings: ConsoleGunCatalog.gun(forKey: gunKey)?.defaults ?? [:])
    }

    static func standards(_ gunKey: String) -> [Int: GunLayout] {
        GunSDLIdentity.slots.reduce(into: [:]) { $0[$1] = standard(gunKey) }
    }

    func buttons(for input: String) -> [GunPadButton] {
        (bindings[input] ?? []).compactMap(\.padControl).compactMap(GunPadButton.init)
    }
}

/// What the players' guns do in a game.
@MainActor
protocol GunLaunchLayouts: AnyObject {
    /// By gun slot, which is also the player's number. Without a game, the
    /// layouts for the whole console.
    func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout]
}

extension GunLaunchLayouts {
    func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout] {
        GunLayout.standards(gunKey)
    }
}

extension PadLayoutStore {
    func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout] {
        let scope = game.map { PadLayoutScope.game(id: $0.id, consoleKey: gunKey) } ?? .console(key: gunKey)
        return GunSDLIdentity.slots.reduce(into: [:]) {
            $0[$1] = GunLayout(bindings: bindings(for: scope, player: $1, kind: .gun(slot: $1)))
        }
    }
}
