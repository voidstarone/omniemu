import Foundation

/// One of the catalog's console controllers as Dolphin knows it: which
/// kind of port it plugs into and what a Dolphin input profile calls its
/// inputs. Another controller for Dolphin's consoles means another value
/// in `all`.
///
/// Names are those of Dolphin's sources (Core/HW/GCPadEmu.cpp,
/// WiimoteEmu/WiimoteEmu.cpp and WiimoteEmu/Extension/*.cpp).
struct DolphinController: Sendable {
    /// Where a player's controller connects. Dolphin keeps settings and
    /// profiles for each kind apart.
    enum Port: CaseIterable, Sendable {
        case gameCube, wiiRemote

        /// Folder of its profiles under `Config/Profiles`.
        var profileFolder: String { self == .gameCube ? "GCPad" : "Wiimote" }
        /// File and sections of the user's own controllers.
        var settingsFile: String { self == .gameCube ? "GCPadNew.ini" : "WiimoteNew.ini" }
        func settingsSection(player: Int) -> String { (self == .gameCube ? "GCPad" : "Wiimote") + String(player) }

        // Keys in a game's `[Controls]` section. The plugs count from 0.
        func profileKey(player: Int) -> String { (self == .gameCube ? "PadProfile" : "WiimoteProfile") + String(player) }
        func plugKey(player: Int) -> String { (self == .gameCube ? "PadType" : "WiimoteSource") + String(player - 1) }
        /// `SIDEVICE_GC_CONTROLLER` and `WiimoteSource::Emulated`.
        var pluggedIn: String { self == .gameCube ? "6" : "1" }
        static let unplugged = "0"
        /// `WiimoteSource::Real`: Dolphin gives the player a remote that is
        /// connected to the Mac, as soon as there is one.
        static let realRemote = "2"
        /// The key in the user's own settings that `plugKey` stands in for.
        static let sourceKey = "Source"
    }

    let port: Port
    /// Dolphin's names per `ConsoleInput` id; most inputs have one.
    let inputNames: [String: [String]]
    /// What makes the controller this one, whatever the user set before.
    var fixedSettings: [String: String] = [:]
    /// Written unless the user has a value of their own for the same pad.
    var defaultSettings: [String: String] = [:]

    /// By `ConsoleControllerCatalog` key.
    static let all: [String: DolphinController] = [
        "gamecube": gameCube,
        ConsoleControllerCatalog.gameCubeOnWiiKey: gameCube,
        "wii": wiiRemote(extension: "Nunchuk", inputs: nunchuk, roundSticks: ["Nunchuk/Stick"]),
        ConsoleControllerCatalog.wiiRemoteKey: wiiRemote(),
        ConsoleControllerCatalog.sidewaysWiiRemoteKey: wiiRemote(sideways: true),
        ConsoleControllerCatalog.classicWiiKey: DolphinController(
            port: .wiiRemote,
            inputNames: classic,
            fixedSettings: ["Extension": "Classic", sidewaysOption: "False", uprightOption: "False"],
            defaultSettings: calibration(of: ["Classic/Left Stick", "Classic/Right Stick"])
        ),
    ]

    // MARK: - Controllers

    private static let gameCube = DolphinController(
        port: .gameCube,
        inputNames: [
            "button_a": ["Buttons/A"], "button_b": ["Buttons/B"], "button_x": ["Buttons/X"], "button_y": ["Buttons/Y"],
            "button_z": ["Buttons/Z"], "button_start": ["Buttons/Start"],
            "trigger_left": ["Triggers/L", "Triggers/L-Analog"], "trigger_right": ["Triggers/R", "Triggers/R-Analog"],
        ].merging(directions("dpad_", "D-Pad")) { $1 }
            .merging(directions("stick_left.", "Main Stick")) { $1 }
            .merging(directions("stick_right.", "C-Stick")) { $1 },
        defaultSettings: calibration(of: ["Main Stick", "C-Stick"])
    )

    private static let sidewaysOption = "Options/Sideways Wiimote"
    private static let uprightOption = "Options/Upright Wiimote"

    /// With the option on, Dolphin turns the d-pad and motions to match the
    /// way the remote is held, so directions are the player's either way.
    private static func wiiRemote(
        extension attachment: String = "None", sideways: Bool = false,
        inputs: [String: [String]] = [:], roundSticks: [String] = []
    ) -> DolphinController {
        DolphinController(
            port: .wiiRemote,
            inputNames: remote.merging(inputs) { $1 },
            fixedSettings: [
                "Extension": attachment, sidewaysOption: sideways ? "True" : "False", uprightOption: "False",
            ],
            defaultSettings: calibration(of: ["IR", "Tilt", "Swing"] + roundSticks)
        )
    }

    private static let remote: [String: [String]] = [
        "button_a": ["Buttons/A"], "button_b": ["Buttons/B"], "button_1": ["Buttons/1"], "button_2": ["Buttons/2"],
        "button_minus": ["Buttons/-"], "button_plus": ["Buttons/+"], "button_home": ["Buttons/Home"],
        "shake": ["Shake/X", "Shake/Y", "Shake/Z"],
    ].merging(directions("dpad_", "D-Pad")) { $1 }
        .merging(directions("pointer.", "IR")) { $1 }
        .merging(directions("tilt.", "Tilt", up: "Forward", down: "Backward")) { $1 }
        .merging(directions("swing.", "Swing")) { $1 }

    private static let nunchuk: [String: [String]] = [
        "button_c": ["Nunchuk/Buttons/C"], "button_z": ["Nunchuk/Buttons/Z"],
        "nunchuk_shake": ["Nunchuk/Shake/X", "Nunchuk/Shake/Y", "Nunchuk/Shake/Z"],
    ].merging(directions("stick.", "Nunchuk/Stick")) { $1 }

    private static let classic: [String: [String]] = [
        "button_a": ["Classic/Buttons/A"], "button_b": ["Classic/Buttons/B"],
        "button_x": ["Classic/Buttons/X"], "button_y": ["Classic/Buttons/Y"],
        "button_minus": ["Classic/Buttons/-"], "button_plus": ["Classic/Buttons/+"],
        "button_home": ["Classic/Buttons/Home"],
        "shoulder_left": ["Classic/Triggers/L", "Classic/Triggers/L-Analog"],
        "shoulder_right": ["Classic/Triggers/R", "Classic/Triggers/R-Analog"],
        "trigger_left": ["Classic/Buttons/ZL"], "trigger_right": ["Classic/Buttons/ZR"],
    ].merging(directions("dpad_", "Classic/D-Pad")) { $1 }
        .merging(directions("stick_left.", "Classic/Left Stick")) { $1 }
        .merging(directions("stick_right.", "Classic/Right Stick")) { $1 }

    // MARK: - Parts

    private static func directions(
        _ prefix: String, _ group: String, up: String = "Up", down: String = "Down"
    ) -> [String: [String]] {
        [
            prefix + "up": ["\(group)/\(up)"], prefix + "down": ["\(group)/\(down)"],
            prefix + "left": ["\(group)/Left"], prefix + "right": ["\(group)/Right"],
        ]
    }

    /// Tells Dolphin that a pad's sticks move in a circle, as its own "SDL
    /// Gamepad" profile does.
    private static func calibration(of groups: [String]) -> [String: String] {
        groups.reduce(into: [:]) { $0["\($1)/Calibration"] = "100.00" }
    }
}
