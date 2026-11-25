import Foundation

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
        fileSystem: FileSystem = DefaultFileSystem()
    ) -> URL? {
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        let url = ctrlrDir.appendingPathComponent("\(ctrlrName).cfg")
        let content = Self.contents(system: system, games: games)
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
    static func contents(system: MAMEMappingConfig, games: [String: MAMEGameMapping]) -> String {
        var sections: [String] = [systemSection(
            name: "default",
            lightGun: system.lightGun,
            fightPad: system.fightPad,
            gamepad: system.gamepad
        )]
        for (name, mapping) in games.sorted(by: { $0.key < $1.key }) where !mapping.isEmpty {
            sections.append(systemSection(
                name: name,
                lightGun: mapping.lightGun,
                fightPad: mapping.fightPad,
                gamepad: mapping.gamepad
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
        gamepad: MAMEDeviceAssignment?
    ) -> String {
        var ports: [String] = []
        if let lightGun {
            ports += lightGunPorts(assignment: lightGun)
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
    /// device index is the GUNCODE number. GUNCODE_1 defaults to P1 and
    /// GUNCODE_2 to P2; the explicit binding here keeps the pairing
    /// pinned to the user's assignment.
    private static func lightGunPorts(assignment: MAMEDeviceAssignment) -> [String] {
        let p1 = assignment.player1Index
        let p2 = assignment.player2Index
        return [
            port(type: "P1_LIGHTGUN_X", sequence: "GUNCODE_\(p1)_X"),
            port(type: "P1_LIGHTGUN_Y", sequence: "GUNCODE_\(p1)_Y"),
            port(type: "P1_BUTTON1", sequence: "GUNCODE_\(p1)_BUTTON1"),
            port(type: "P2_LIGHTGUN_X", sequence: "GUNCODE_\(p2)_X"),
            port(type: "P2_LIGHTGUN_Y", sequence: "GUNCODE_\(p2)_Y"),
            port(type: "P2_BUTTON1", sequence: "GUNCODE_\(p2)_BUTTON1"),
        ]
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
