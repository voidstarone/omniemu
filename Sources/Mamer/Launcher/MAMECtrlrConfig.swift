import Foundation
import GunCalibrationLib

/// Writes the MAME controller file that pins each player slot to a
/// physical controller, layered per system, per game, per controller
/// type and per controller:
///
/// - per system: the `<system name="default">` section holds the
///   system-wide assignments from MAMEMappingConfig;
/// - per game: one `<system name="<rom>">` section per override in the
///   game mapping store (MAME layers named systems over default);
/// - per controller type: light guns bind GUNCODE devices (the IOHID
///   lightgun provider registers each MamerGunHID virtual mouse as its
///   own lightgun), fight sticks and gamepads bind JOYCODE devices with
///   the matching port sets;
/// - per controller: each player slot binds its own GUNCODE_<n> /
///   JOYCODE_<n> index, so USB enumeration order cannot shuffle players.
///
/// The file is written idempotently into the MAME ctrlr directory and
/// passed via `-ctrlr mamer` for launches whose controller kinds
/// participate in the mapping system, so unmapped games keep whatever
/// ctrlr mame.ini configures.
enum MAMECtrlrConfig {
    static let ctrlrName = "mamer"

    /// Legacy name from the two-gun-only era; removed when found so a
    /// stale file never outlives its contents.
    static let legacyCtrlrName = "mamer-guns"

    /// Writes the ctrlr file when missing or changed, and removes the
    /// legacy file. Returns the file URL on success (written or already
    /// current), nil on failure.
    @discardableResult
    static func ensure(
        in mameDirectory: URL,
        system: MAMEMappingConfig = MAMEMappingConfig(),
        games: [String: MAMEGameMapping] = [:],
        reaperBindings: ReaperBindingConfig = ReaperBindingConfig(),
        fileSystem: FileSystem = DefaultFileSystem()
    ) -> URL? {
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        let url = ctrlrDir.appendingPathComponent("\(ctrlrName).cfg")
        let content = Self.contents(system: system, games: games, reaperBindings: reaperBindings)
        do {
            try fileSystem.createDirectory(at: ctrlrDir, withIntermediateDirectories: true)
            if let existingData = try? fileSystem.readData(from: url),
               String(data: existingData, encoding: .utf8) == content {
                removeLegacyFile(in: ctrlrDir, fileSystem: fileSystem)
                return url
            }
            guard let data = content.data(using: .utf8) else { return nil }
            try fileSystem.writeData(data, to: url, options: Data.WritingOptions.atomic)
            removeLegacyFile(in: ctrlrDir, fileSystem: fileSystem)
            NSLog("Mamer ctrlr file written: %@", url.path)
            return url
        } catch {
            NSLog("Mamer ctrlr write failed: %@", error.localizedDescription)
            return nil
        }
    }

    private static func removeLegacyFile(in ctrlrDir: URL, fileSystem: FileSystem) {
        let legacy = ctrlrDir.appendingPathComponent("\(legacyCtrlrName).cfg")
        guard fileSystem.fileExists(atPath: legacy.path) else { return }
        try? fileSystem.removeItem(at: legacy)
    }

    /// The ctrlr XML. The default system carries every mapped kind's
    /// system-wide assignment; each named system repeats only the kinds
    /// that game overrides, and MAME layers them over the default.
    static func contents(
        system: MAMEMappingConfig,
        games: [String: MAMEGameMapping],
        reaperBindings: ReaperBindingConfig = ReaperBindingConfig()
    ) -> String {
        var sections: [String] = [systemSection(
            name: "default",
            lightGun: system.lightGun,
            fightPad: system.fightPad,
            gamepad: system.gamepad,
            gunSticks: system.gunSticks,
            reaperBindings: reaperBindings
        )]
        for (name, mapping) in games.sorted(by: { $0.key < $1.key }) where !mapping.isEmpty {
            sections.append(systemSection(
                name: name,
                lightGun: mapping.lightGun,
                fightPad: mapping.fightPad,
                gamepad: mapping.gamepad,
                gunSticks: system.gunSticks,
                reaperBindings: reaperBindings
            ))
        }
        return """
        <?xml version="1.0"?>
        <!-- Mamer-generated controller mapping. Light guns drive the
             light-gun ports through GUNCODE_<n> (one IOHID lightgun
             device per gun); fight sticks and gamepads drive joystick
             and button ports through JOYCODE_<n>.
             The "default" system holds the system-wide assignments from
             Preferences; named systems hold per-game overrides from the
             game's Get Info panel. Edit this file only to inspect — Mamer
             rewrites it on the next launch. -->
        <mameconfig version="10">
        \(sections.joined(separator: "\n"))
        </mameconfig>
        """
    }

    /// One `<system>` section. Nil assignments leave that kind untouched
    /// in this system (it inherits the default system's bindings).
    private static func systemSection(
        name: String,
        lightGun: MAMEDeviceAssignment?,
        fightPad: MAMEDeviceAssignment?,
        gamepad: MAMEDeviceAssignment?,
        gunSticks: MAMEDeviceAssignment?,
        reaperBindings: ReaperBindingConfig
    ) -> String {
        var ports: [String] = []
        if let lightGun {
            ports += lightGunPorts(assignment: lightGun, gunSticks: gunSticks, reaperBindings: reaperBindings)
        }
        if let fightPad {
            ports += stickPorts(assignment: fightPad, player: 1, buttons: 1...6)
            ports += stickPorts(assignment: fightPad, player: 2, buttons: 1...6)
        }
        if let gamepad {
            ports += stickPorts(assignment: gamepad, player: 1, buttons: 1...8)
            ports += stickPorts(assignment: gamepad, player: 2, buttons: 1...8)
        }
        return """
            <system name="\(escapeAttribute(name))">
                <input>
        \(ports.map(indentPort).joined(separator: "\n"))
                </input>
            </system>
        """
    }

    /// Light gun ports: each gun is a MAME lightgun device (registered
    /// by the IOHID provider from the MamerGunHID virtual mice), and the
    /// device index is the GUNCODE number. Aim axes are always bound.
    /// Every button control adds a port row whose sequence is the
    /// control's mouse button on the gun's GUNCODE device; key-based
    /// controls (front barrel, rear barrel) sequence through the gun's
    /// virtual stick (JOYCODE device) on the button the dext maps the
    /// key to. The sticks must be pinned by the Detect flow first — nil
    /// `gunSticks` skips every stick sequence.
    private static func lightGunPorts(
        assignment: MAMEDeviceAssignment,
        gunSticks: MAMEDeviceAssignment?,
        reaperBindings: ReaperBindingConfig
    ) -> [String] {
        let p1 = assignment.player1Index
        let p2 = assignment.player2Index

        // Default mouse button per control when the user captured
        // nothing: trigger 1, side/pedal 2, magazine 3.
        func defaultButton(for controlID: String) -> UInt32? {
            switch controlID {
            case "trigger": return 1
            case "sideButton": return 2
            case "magazineButton": return 3
            default: return nil
            }
        }

        // Default MAME port per button control: trigger BUTTON1, side
        // button + foot pedal BUTTON2 (Time Crisis names BUTTON2
        // "Pedal"), magazine BUTTON3, front barrel START (START1 on the
        // P1 gun, START2 on the P2 gun). The rear barrel defaults to
        // nothing.
        func defaultPort(for controlID: String) -> String? {
            switch controlID {
            case "trigger": return "BUTTON1"
            case "sideButton": return "BUTTON2"
            case "magazineButton": return "BUTTON3"
            case "reloadButton": return "START"
            default: return nil
            }
        }

        // Catalog token to the MAME port name for one player: paired
        // tokens get the player's number (START -> P1_START1 /
        // P2_START2, COIN -> COIN1/COIN2); the rest keep their name.
        func mamePort(base: String, player: Int) -> String? {
            switch base {
            case "BUTTON1", "BUTTON2", "BUTTON3", "SERVICE1", "TILT":
                return "P\(player)_\(base)"
            case "START": return "P\(player)_START\(player)"
            case "COIN": return "P\(player)_COIN\(player)"
            default: return nil
            }
        }

        // Stick button the dext maps a key-based control's key to
        // (MamerGunRealDevice::decodeKeyboardReport): reload 1/2 -> B4,
        // aux/hold 6/8 -> B5.
        func stickButton(for controlID: String) -> Int? {
            switch controlID {
            case "reloadButton": return 4
            case "auxHoldButton": return 5
            default: return nil
            }
        }

        // Port base -> sequence, per player. The effective target is the
        // user's rebinding, else the control's default port; an
        // explicitly unbound control ("" token) skips. Duplicate ports
        // keep their first sequence.
        var ports: [String] = []
        let orderedControls = RS3ReaperProfile.controls.map(\.id)
        for (player, gunIndex) in [(1, p1), (2, p2)] {
            var sequenceByPort: [String: String] = [:]
            for controlID in orderedControls {
                let binding = reaperBindings.binding(for: controlID)
                let target = binding?.target(forBackend: "mame")
                let portBase = target ?? defaultPort(for: controlID)
                guard let portBase, !portBase.isEmpty, sequenceByPort[portBase] == nil else { continue }

                let sequence: String?
                if binding?.rawInput?.kind == .button {
                    guard let button = binding?.rawInput?.usage, (1...3).contains(button) else { continue }
                    sequence = "GUNCODE_\(gunIndex)_BUTTON\(button)"
                } else if let defaultButton = defaultButton(for: controlID) {
                    sequence = "GUNCODE_\(gunIndex)_BUTTON\(defaultButton)"
                } else if let stickButton = stickButton(for: controlID),
                          let stickIndex = player == 1 ? gunSticks?.player1Index : gunSticks?.player2Index {
                    sequence = "JOYCODE_\(stickIndex)_BUTTON\(stickButton)"
                } else {
                    sequence = nil
                }
                guard let sequence else { continue }
                sequenceByPort[portBase] = sequence
            }

            ports.append(port(type: "P\(player)_LIGHTGUN_X", sequence: "GUNCODE_\(gunIndex)_X"))
            ports.append(port(type: "P\(player)_LIGHTGUN_Y", sequence: "GUNCODE_\(gunIndex)_Y"))
            for base in GunTargetCatalog.mame.map(\.token) {
                guard let sequence = sequenceByPort[base],
                      let portName = mamePort(base: base, player: player) else { continue }
                ports.append(port(type: portName, sequence: sequence))
            }
        }
        return ports
    }

    /// Fight stick and gamepad ports: analog stick axes read as switch
    /// inputs, plus the button row. Keyboard defaults join the sequence
    /// with OR where MAME ships them, so desktop play keeps working.
    private static func stickPorts(
        assignment: MAMEDeviceAssignment,
        player: Int,
        buttons: ClosedRange<Int>
    ) -> [String] {
        let joy = player == 1 ? assignment.player1Index : assignment.player2Index
        let p = "P\(player)"
        var ports: [String] = [
            port(type: "\(p)_JOYSTICK_UP", sequence: withKeyboard("JOYCODE_\(joy)_YAXIS_UP_SWITCH", keyboard: "KEYCODE_\(player == 1 ? "UP" : "I")")),
            port(type: "\(p)_JOYSTICK_DOWN", sequence: withKeyboard("JOYCODE_\(joy)_YAXIS_DOWN_SWITCH", keyboard: "KEYCODE_\(player == 1 ? "DOWN" : "K")")),
            port(type: "\(p)_JOYSTICK_LEFT", sequence: withKeyboard("JOYCODE_\(joy)_XAXIS_LEFT_SWITCH", keyboard: "KEYCODE_\(player == 1 ? "LEFT" : "J")")),
            port(type: "\(p)_JOYSTICK_RIGHT", sequence: withKeyboard("JOYCODE_\(joy)_XAXIS_RIGHT_SWITCH", keyboard: "KEYCODE_\(player == 1 ? "RIGHT" : "L")")),
        ]
        for button in buttons {
            ports.append(port(
                type: "\(p)_BUTTON\(button)",
                sequence: withKeyboard("JOYCODE_\(joy)_BUTTON\(button)", keyboard: buttonKeyboard(player: player, button: button))
            ))
        }
        return ports
    }

    /// MAME's built-in keyboard default for a player button, when one
    /// exists; buttons beyond the defaults have none.
    private static func buttonKeyboard(player: Int, button: Int) -> String? {
        let defaults: [[String?]] = [
            ["KEYCODE_LCONTROL", "KEYCODE_LALT", "KEYCODE_SPACE", "KEYCODE_LSHIFT", "KEYCODE_Z", "KEYCODE_X", nil, nil],
            ["KEYCODE_A", "KEYCODE_S", "KEYCODE_Q", "KEYCODE_W", nil, nil, nil, nil],
        ]
        guard player == 1 || player == 2 else { return nil }
        return defaults[player - 1][button - 1]
    }

    private static func withKeyboard(_ sequence: String, keyboard: String?) -> String {
        guard let keyboard else { return sequence }
        return "\(sequence) OR \(keyboard)"
    }

    private static func port(type: String, sequence: String) -> String {
        """
        <port type="\(type)">
                    <newseq type="standard">\(sequence)</newseq>
                </port>
        """
    }

    /// Indents a multi-line port block one level for its input section.
    private static func indentPort(_ portXML: String) -> String {
        portXML.components(separatedBy: "\n")
            .map { "        \($0)" }
            .joined(separator: "\n")
    }

    private static func escapeAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
