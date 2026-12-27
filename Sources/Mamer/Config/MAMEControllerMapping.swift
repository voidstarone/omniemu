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
        Self.slots[kind].map { self[keyPath: $0] }
    }

    /// The one place that says which controller kind lives in which stored
    /// property; `MAMEMappingResolver.mappedKinds` is derived from it.
    static var slots: [ControllerKind: WritableKeyPath<MAMEMappingConfig, MAMEDeviceAssignment>] {
        [.lightGun: \.lightGun, .fightPad: \.fightPad, .gamepad: \.gamepad]
    }
}

/// Per-game MAME control overrides (the "per game" layer), keyed by rom
/// set name: device assignments per controller kind plus input sequences
/// per port. Only what a game actually overrides is stored; a missing
/// kind inherits the system-wide assignment, a missing port the global
/// port override (or the generated binding).
struct MAMEGameMapping: Codable, Equatable, Sendable {
    var lightGun: MAMEDeviceAssignment?
    var fightPad: MAMEDeviceAssignment?
    var gamepad: MAMEDeviceAssignment?
    /// Port to input sequence for this game only.
    var ports = MAMEPortOverrides()

    var isEmpty: Bool {
        ports.isEmpty && Self.slots.values.allSatisfy { self[keyPath: $0] == nil }
    }

    func assignment(for kind: ControllerKind) -> MAMEDeviceAssignment? {
        guard let slot = Self.slots[kind] else { return nil }
        return self[keyPath: slot]
    }

    /// Replaces the assignment for one kind; nil clears it. Kinds outside
    /// the mapping system are ignored.
    mutating func set(_ assignment: MAMEDeviceAssignment?, for kind: ControllerKind) {
        guard let slot = Self.slots[kind] else { return }
        self[keyPath: slot] = assignment
    }

    /// Mirrors `MAMEMappingConfig.slots` for the optional per-game rows.
    static var slots: [ControllerKind: WritableKeyPath<MAMEGameMapping, MAMEDeviceAssignment?>] {
        [.lightGun: \.lightGun, .fightPad: \.fightPad, .gamepad: \.gamepad]
    }
}

/// Decoding lives in an extension so the memberwise initializer stays.
extension MAMEGameMapping {
    private enum CodingKeys: String, CodingKey {
        case lightGun
        case fightPad
        case gamepad
        case ports
    }

    /// Mappings saved before per-game port overrides existed have no
    /// `ports` key; a damaged one is dropped rather than failing the
    /// whole per-game file.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lightGun = try container.decodeIfPresent(MAMEDeviceAssignment.self, forKey: .lightGun)
        fightPad = try container.decodeIfPresent(MAMEDeviceAssignment.self, forKey: .fightPad)
        gamepad = try container.decodeIfPresent(MAMEDeviceAssignment.self, forKey: .gamepad)
        ports = (try? container.decodeIfPresent(MAMEPortOverrides.self, forKey: .ports)) ?? MAMEPortOverrides()
    }

    /// Writes only what is set, so games without port overrides keep the
    /// shape older builds read.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(lightGun, forKey: .lightGun)
        try container.encodeIfPresent(fightPad, forKey: .fightPad)
        try container.encodeIfPresent(gamepad, forKey: .gamepad)
        if !ports.isEmpty {
            try container.encode(ports, forKey: .ports)
        }
    }
}

/// Pure resolution rules for the layered mapping system: per-game
/// override wins over the system-wide row, and the ctrlr file only
/// applies to games whose controller kinds participate.
enum MAMEMappingResolver {
    /// Controller kinds that participate in the MAME mapping system,
    /// derived from the system-wide mapping's keyed slots.
    static var mappedKinds: Set<ControllerKind> {
        Set(MAMEMappingConfig.slots.keys)
    }

    /// The effective assignment for one game and controller kind.
    static func resolve(
        system: MAMEMappingConfig,
        game: MAMEGameMapping?,
        kind: ControllerKind
    ) -> MAMEDeviceAssignment? {
        game?.assignment(for: kind) ?? system.assignment(for: kind)
    }

    /// True when the game's MAME launch should pass the ctrlr file: the
    /// game uses a mapped controller kind, carries its own override, or
    /// the user set global port overrides (which apply to every game).
    static func applies(
        to game: GameDefinition,
        override: MAMEGameMapping?,
        globalPorts: MAMEPortOverrides = MAMEPortOverrides()
    ) -> Bool {
        if let override, !override.isEmpty { return true }
        if !globalPorts.isEmpty { return true }
        return !game.controllerKinds.isDisjoint(with: mappedKinds)
    }

    /// Lowest legal MAME device index for a controller kind. Every mapped
    /// class numbers from 1 (GUNCODE_1 / JOYCODE_1 are the first devices
    /// of their class — lightgun devices carry no merged system pointer
    /// the way MOUSECODE did), so no kind has a different base today and
    /// the result does not depend on `kind`; callers go through here so a
    /// kind that needs another base has one place to change.
    static func minimumIndex(for kind: ControllerKind) -> Int {
        1
    }
}
