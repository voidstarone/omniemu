import Foundation

/// The controller part of a DuckStation game settings file for players
/// using their own pads.
enum DuckStationPadConfig {
    /// The port section for one of the PlayStation's controllers. The
    /// digital one has the sticks' keys too, so that the user's own stick
    /// bindings are not carried over to it.
    static func section(forController key: String) -> SDLPadSection {
        let isNeGcon = key == ConsoleControllerCatalog.neGconKey
        return SDLPadSection(
            inputNames: isNeGcon ? neGconInputNames : SDLPadSection.dualShockInputNames,
            faceNames: ["A", "B", "X", "Y"],
            padTypes: [padTypes[key] ?? "AnalogController"],
            hasMotors: !isNeGcon
        )
    }

    private static let padTypes = [
        ConsoleControllerCatalog.digitalPlayStationKey: "DigitalController",
        ConsoleControllerCatalog.neGconKey: "NeGcon",
    ]

    /// Binding names in DuckStation's negcon.cpp. It reads I, II, L and the
    /// steering as half axes and the rest as buttons.
    static let neGconInputNames = [
        "twist.left": "SteeringLeft", "twist.right": "SteeringRight",
        "dpad_up": "Up", "dpad_down": "Down", "dpad_left": "Left", "dpad_right": "Right",
        "button_a": "A", "button_b": "B", "button_i": "I", "button_ii": "II",
        "shoulder_left": "L", "shoulder_right": "R", "button_start": "Start",
    ]

    /// Once a game file switches to its own controllers, DuckStation takes
    /// nothing about them from the global file, so ports no player claims
    /// are copied from there.
    static func sections(
        players: [PlayerPad], globalSettings: String, multitap: MultitapState = .usersOwn
    ) -> [String] {
        let mode = multitapMode(multitap, players: players).map { ["\(multitapKey) = \($0)"] } ?? []
        let ports = (INISectionEditor.body(ofSection: "ControllerPorts", in: globalSettings) ?? [])
            .filter { !$0.hasPrefix("UseGameSettingsForController") }
            .filter { mode.isEmpty || !$0.hasPrefix(multitapKey) }
        let pads = (1...8).compactMap { port -> [String]? in
            let base = INISectionEditor.body(ofSection: "Pad\(port)", in: globalSettings)
            guard let player = players.first(where: { PlayStationMultitap.pad(forPlayer: $0.player, multitap) == port }) else {
                return base.map { ["[Pad\(port)]"] + $0 }
            }
            return ["[Pad\(port)]"] + section(forController: player.controllerKey)
                .body(for: player, device: deviceName(player.pad), base: base ?? [])
        }
        return [(DuckStationGunConfigWriter.controllerPortsSection + ports + mode).joined(separator: "\n")]
            + pads.map { $0.joined(separator: "\n") }
    }

    private static let multitapKey = "MultitapMode"

    /// Nil to keep the user's own.
    private static func multitapMode(_ state: MultitapState, players: [PlayerPad]) -> String? {
        switch state {
        case .plugged: return PlayStationMultitap.needsSecond(players) ? "BothPorts" : "Port1Only"
        case .unplugged: return "Disabled"
        case .usersOwn: return nil
        }
    }

    /// DuckStation's lasting name for a pad (`GetPersistentIdentifier` in
    /// its sdl_input_source.cpp): GUID and serial number, the serial in
    /// hex when it holds anything but letters, digits and dashes.
    static func deviceName(_ pad: ConnectedPad) -> String {
        guard let serial = pad.serial, !serial.isEmpty else { return "SDL-\(pad.guid)" }
        let isPlain = serial.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"):
                return true
            default:
                return false
            }
        }
        if isPlain { return "SDL-\(pad.guid)-\(serial)" }
        return "SDL-SB-\(pad.guid)-" + serial.utf8.map { String(format: "%02x", $0) }.joined()
    }
}
