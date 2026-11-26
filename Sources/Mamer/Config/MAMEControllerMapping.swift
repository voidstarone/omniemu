import Foundation

/// Device index MAME gives one physical controller, per player slot.
/// Lightguns are GUNCODE_<n> (IOHID lightgun provider device order, one
/// device per gun) and joysticks/gamepads JOYCODE_<n>, in MAME's
/// enumeration order. Pinning a player slot to an index stops USB
/// re-enumeration or an extra plugged device from stealing the player.
struct MAMEDeviceAssignment: Codable, Equatable, Sendable {
    /// MAME device index for player 1's controller.
    var player1Index: Int
    /// MAME device index for player 2's controller.
    var player2Index: Int

    init(player1Index: Int, player2Index: Int) {
        self.player1Index = player1Index
        self.player2Index = player2Index
    }
}

/// System-wide MAME device assignments per controller type (the "per
/// controller type" layer of the mapping system). A game's controller
/// kinds pick the rows; the per-game override store can replace rows for
/// one game. Keyboard is deliberately absent: it keeps MAME's built-in
/// defaults.
///
/// Defaults match a two-gun cabinet: the MamerGunHID virtual mice become
/// MAME lightgun devices 1 and 2 (slot 1 = GUNCODE_1, slot 2 =
/// GUNCODE_2, deterministic by PID), and the first two joysticks for
/// fight sticks and gamepads.
struct MAMEMappingConfig: Codable, Equatable, Sendable {
    var lightGun: MAMEDeviceAssignment
    var fightPad: MAMEDeviceAssignment
    var gamepad: MAMEDeviceAssignment
    /// JOYCODE indices for the MamerGunHID virtual gun sticks (which
    /// carry the gun's keyboard buttons and d-pad). Nil means unassigned
    /// — ctrlr generation skips stick sequences until the Detect flow
    /// pins them, so a fight stick never fires a gun's START by
    /// accident.
    var gunSticks: MAMEDeviceAssignment?

    init(
        lightGun: MAMEDeviceAssignment = MAMEDeviceAssignment(player1Index: 1, player2Index: 2),
        fightPad: MAMEDeviceAssignment = MAMEDeviceAssignment(player1Index: 1, player2Index: 2),
        gamepad: MAMEDeviceAssignment = MAMEDeviceAssignment(player1Index: 1, player2Index: 2),
        gunSticks: MAMEDeviceAssignment? = nil
    ) {
        self.lightGun = lightGun
        self.fightPad = fightPad
        self.gamepad = gamepad
        self.gunSticks = gunSticks
    }

    /// The system-wide assignment for a mapped controller kind; nil for
    /// kinds outside the mapping system (keyboard, wheel, ...).
    func assignment(for kind: ControllerKind) -> MAMEDeviceAssignment? {
        switch kind {
        case .lightGun: return lightGun
        case .fightPad: return fightPad
        case .gamepad: return gamepad
        default: return nil
        }
    }
}

/// Per-game MAME device assignments (the "per game" layer), keyed by rom
/// set name. Only the controller kinds a game actually overrides are
/// stored; a missing kind inherits the system-wide assignment.
struct MAMEGameMapping: Codable, Equatable, Sendable {
    var lightGun: MAMEDeviceAssignment?
    var fightPad: MAMEDeviceAssignment?
    var gamepad: MAMEDeviceAssignment?

    var isEmpty: Bool {
        lightGun == nil && fightPad == nil && gamepad == nil
    }

    func assignment(for kind: ControllerKind) -> MAMEDeviceAssignment? {
        switch kind {
        case .lightGun: return lightGun
        case .fightPad: return fightPad
        case .gamepad: return gamepad
        default: return nil
        }
    }

    /// Replaces the assignment for one kind; nil clears it.
    mutating func set(_ assignment: MAMEDeviceAssignment?, for kind: ControllerKind) {
        switch kind {
        case .lightGun: lightGun = assignment
        case .fightPad: fightPad = assignment
        case .gamepad: gamepad = assignment
        default: return
        }
    }
}

/// Pure resolution rules for the layered mapping system: per-game
/// override wins over the system-wide row, and the ctrlr file only
/// applies to games whose controller kinds participate.
enum MAMEMappingResolver {
    /// Controller kinds that participate in the MAME mapping system.
    static let mappedKinds: Set<ControllerKind> = [.lightGun, .fightPad, .gamepad]

    /// The effective assignment for one game and controller kind.
    static func resolve(
        system: MAMEMappingConfig,
        game: MAMEGameMapping?,
        kind: ControllerKind
    ) -> MAMEDeviceAssignment? {
        game?.assignment(for: kind) ?? system.assignment(for: kind)
    }

    /// True when the game's MAME launch should pass the ctrlr file: the
    /// game uses a mapped controller kind, or carries its own override.
    static func applies(to game: GameDefinition, override: MAMEGameMapping?) -> Bool {
        if let override, !override.isEmpty { return true }
        return !game.controllerKinds.isDisjoint(with: mappedKinds)
    }

    /// Lowest legal MAME device index per controller kind. Lightguns and
    /// joysticks both start at 1 (GUNCODE_1 / JOYCODE_1 are the first
    /// devices of their class — lightgun devices carry no merged system
    /// pointer the way MOUSECODE did).
    static func minimumIndex(for kind: ControllerKind) -> Int {
        1
    }
}
