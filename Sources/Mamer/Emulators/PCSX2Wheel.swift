import Foundation

/// One of the steering wheels PCSX2 plugs into a USB port. Names are those
/// of its usb-pad.cpp and USB.cpp: device "Pad", bindings "Pad_<name>".
struct PCSX2Wheel: Sendable {
    /// `Pad_subtype`: which Logitech wheel the games see.
    private let subtype: Int
    private let section: SDLPadSection

    /// Nil for controllers that are not wheels.
    static func wheel(forController key: String) -> PCSX2Wheel? {
        wheels[key]
    }

    /// The players a game is started with. A light-gun game needs its USB
    /// ports for the guns, so whoever has a wheel is left to the emulator's
    /// own settings there.
    static func players(_ players: [PlayerPad], for game: GameDefinition) -> [PlayerPad] {
        game.isLightGun ? players.filter { wheel(forController: $0.controllerKey) == nil } : players
    }

    /// The Driving Force is what most games know; the Pro turns 900
    /// degrees and has L3 and R3.
    private static let wheels = [
        ConsoleControllerCatalog.drivingForceKey: PCSX2Wheel(subtype: 0, inputNames: inputNames),
        ConsoleControllerCatalog.drivingForceProKey: PCSX2Wheel(
            subtype: 1, inputNames: inputNames.merging(["button_l3": "L3", "button_r3": "R3"]) { $1 }
        ),
    ]

    private init(subtype: Int, inputNames: [String: String]) {
        self.subtype = subtype
        section = SDLPadSection(
            inputNames: inputNames.mapValues { "Pad_" + $0 },
            faceNames: PCSX2PadConfigWriter.section.faceNames,
            padTypes: ["Pad"],
            joystickPrefix: PCSX2PadConfigWriter.section.joystickPrefix
        )
    }

    /// The names of the wheel's inputs, without the device in front.
    private static let inputNames = [
        "steering.left": "SteeringLeft", "steering.right": "SteeringRight",
        "pedal_gas": "Throttle", "pedal_brake": "Brake",
        "dpad_up": "DPadUp", "dpad_down": "DPadDown", "dpad_left": "DPadLeft", "dpad_right": "DPadRight",
        "button_cross": "Cross", "button_circle": "Circle", "button_square": "Square", "button_triangle": "Triangle",
        "shoulder_left": "L1", "shoulder_right": "R1", "trigger_left": "L2", "trigger_right": "R2",
        "button_select": "Select", "button_start": "Start",
    ]

    /// Ids of the inputs PCSX2 reads.
    var inputIDs: Set<String> { Set(section.inputNames.keys) }

    /// The USB port's section.
    func body(for player: PlayerPad, device: String) -> [String] {
        ["Type = Pad", "Pad_subtype = \(subtype)"] + section.bindings(for: player, device: device)
    }
}
