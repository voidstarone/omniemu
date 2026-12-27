import Foundation

/// The controller part of a DuckStation game settings file for players
/// using their own pads.
enum DuckStationPadConfig {
    /// The port section for one of the PlayStation's controllers. It knows
    /// the sticks' keys for the digital one too, so that the user's own
    /// stick bindings are not carried over to it.
    static func section(forController key: String) -> SDLPadSection {
        SDLPadSection(
            inputNames: SDLPadSection.dualShockInputNames,
            faceNames: ["A", "B", "X", "Y"],
            padTypes: [key == ConsoleControllerCatalog.digitalPlayStationKey ? "DigitalController" : "AnalogController"]
        )
    }

    /// Once a game file switches to its own controllers, DuckStation takes
    /// nothing about them from the global file, so ports no player claims
    /// are copied from there.
    static func sections(players: [PlayerPad], globalSettings: String) -> [String] {
        let ports = (INISectionEditor.body(ofSection: "ControllerPorts", in: globalSettings) ?? [])
            .filter { !$0.hasPrefix("UseGameSettingsForController") }
        let pads = DuckStationGunConfigWriter.ports.compactMap { port -> [String]? in
            let base = INISectionEditor.body(ofSection: "Pad\(port)", in: globalSettings)
            guard let player = players.first(where: { $0.player == port }) else {
                return base.map { ["[Pad\(port)]"] + $0 }
            }
            return ["[Pad\(port)]"] + section(forController: player.controllerKey)
                .body(for: player, device: deviceName(player.pad), base: base ?? [])
        }
        return [(DuckStationGunConfigWriter.controllerPortsSection + ports).joined(separator: "\n")]
            + pads.map { $0.joined(separator: "\n") }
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
