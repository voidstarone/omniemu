import Foundation

/// A MAME input sequence seen as its OR-ed alternatives:
/// "KEYCODE_A OR JOYCODE_1_BUTTON1" is two of them. An alternative may be
/// a combination ("KEYCODE_A NOT KEYCODE_B") and is kept whole.
struct MAMEInputAlternatives: Equatable, Sendable {
    /// MAME's sequence for a port nothing drives.
    static let unbound = "NONE"

    private(set) var items: [String]

    init(items: [String] = []) {
        self.items = items
    }

    init(_ sequence: String) {
        items = sequence.components(separatedBy: " OR ").filter { !$0.isEmpty && $0 != Self.unbound }
    }

    var sequence: String {
        items.isEmpty ? Self.unbound : items.joined(separator: " OR ")
    }

    /// Without the inputs of any joystick or pad.
    var withoutJoysticks: MAMEInputAlternatives {
        MAMEInputAlternatives(items: items.filter { !$0.hasPrefix("JOYCODE_") })
    }

    func adding(_ other: MAMEInputAlternatives) -> MAMEInputAlternatives {
        var result = self
        for item in other.items where !result.items.contains(item) {
            result.items.append(item)
        }
        return result
    }
}

/// Input codes MAME's SDL game controller provider (its macOS default)
/// gives a pad with analog triggers. Taken from `sdl_game_controller_device`
/// in MAME's input_sdl.cpp; pads whose triggers are plain buttons
/// number their buttons differently.
enum MAMEPadCode {
    private static func item(for control: PadControl) -> String {
        switch control {
        case .south: return "BUTTON1"
        case .east: return "BUTTON2"
        case .west: return "BUTTON3"
        case .north: return "BUTTON4"
        case .leftShoulder: return "BUTTON5"
        case .rightShoulder: return "BUTTON6"
        case .leftStickPress: return "BUTTON7"
        case .rightStickPress: return "BUTTON8"
        // A pulled trigger reads as the negative half of its slider.
        case .leftTrigger: return "SLIDER1_NEG_SWITCH"
        case .rightTrigger: return "SLIDER2_NEG_SWITCH"
        case .select: return "SELECT"
        case .start: return "START"
        case .dpadUp: return "HAT1UP"
        case .dpadDown: return "HAT1DOWN"
        case .dpadLeft: return "HAT1LEFT"
        case .dpadRight: return "HAT1RIGHT"
        case .leftStickUp: return "YAXIS_UP_SWITCH"
        case .leftStickDown: return "YAXIS_DOWN_SWITCH"
        case .leftStickLeft: return "XAXIS_LEFT_SWITCH"
        case .leftStickRight: return "XAXIS_RIGHT_SWITCH"
        case .rightStickUp: return "RZAXIS_NEG_SWITCH"
        case .rightStickDown: return "RZAXIS_POS_SWITCH"
        case .rightStickLeft: return "ZAXIS_NEG_SWITCH"
        case .rightStickRight: return "ZAXIS_POS_SWITCH"
        }
    }

    /// The code of one control on MAME joystick number `joystick`.
    static func code(for control: PadControl, joystick: Int) -> String {
        "JOYCODE_\(joystick)_\(item(for: control))"
    }
}

/// The players' own pads as rows of MAME's controller file.
struct MAMEPadPorts: Equatable, Sendable {
    /// Ties a device to a joystick number, whatever order MAME finds
    /// devices in.
    struct Pin: Equatable, Sendable {
        /// Part of MAME's device id: the SDL GUID.
        let device: String
        let joystick: Int
    }

    let pins: [Pin]
    /// Pad and keyboard inputs per port type, for the players with a pad.
    private let inputs: [String: MAMEInputAlternatives]

    static let none = MAMEPadPorts(players: [], gunSticks: nil)

    /// - Parameter gunSticks: the joystick numbers the guns' virtual
    ///   sticks are bound by. Pads take other numbers, and the sticks are
    ///   pinned too, since pinning a pad swaps it with whatever was there.
    init(players: [PlayerPad], gunSticks: MAMEDeviceAssignment?) {
        let guns = gunSticks.map { [$0.player1Index, $0.player2Index] } ?? []
        var free = (1...16).filter { !guns.contains($0) }
        var pins: [Pin] = []
        var inputs: [String: MAMEInputAlternatives] = [:]
        for player in players {
            // The player's own number when it is free, so the file reads
            // naturally.
            let joystick = free.remove(at: free.firstIndex(of: player.player) ?? 0)
            pins.append(Pin(device: player.pad.guid, joystick: joystick))
            for (input, port) in Self.ports(player: player.player) {
                let codes = player.controls(for: input).map { MAMEPadCode.code(for: $0, joystick: joystick) }
                inputs[port] = MAMEInputAlternatives(items: codes)
            }
            for (port, key) in Self.keyboard(player: player.player) {
                inputs[port] = inputs[port]?.adding(MAMEInputAlternatives(key))
            }
        }
        if !players.isEmpty {
            pins += zip(GunSDLIdentity.slots, guns).map {
                Pin(device: GunSDLIdentity.stickGuid(slot: $0), joystick: $1)
            }
        }
        self.pins = pins
        self.inputs = inputs
    }

    var portTypes: [String] { inputs.keys.sorted() }

    /// The sequence of a port some player's pad drives: the pad first (MAME
    /// drops what is beyond eight alternatives), then `others`. Nil for
    /// ports no pad drives.
    func sequence(forPort type: String, besides others: MAMEInputAlternatives) -> String? {
        inputs[type]?.adding(others).sequence
    }

    /// MAME port type per `ConsoleInput` id of the arcade panel.
    private static func ports(player: Int) -> [String: String] {
        var ports = ["up", "down", "left", "right"].reduce(into: [:]) {
            $0["stick.\($1)"] = "P\(player)_JOYSTICK_\($1.uppercased())"
        }
        for button in 1...6 { ports["button_\(button)"] = "P\(player)_BUTTON\(button)" }
        // Start and coin ports carry the player as a suffix in MAME.
        ports["button_start"] = "START\(player)"
        ports["button_coin"] = "COIN\(player)"
        return ports
    }

    /// MAME's own keys for the ports Mamer does not otherwise write.
    private static func keyboard(player: Int) -> [String: String] {
        ["START\(player)": "KEYCODE_\(player)", "COIN\(player)": "KEYCODE_\(player + 4)"]
    }
}
