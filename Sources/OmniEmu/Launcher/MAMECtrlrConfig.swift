import Foundation

/// Writes the MAME controller file that pins each player slot to a
/// physical controller, layered per system, per game, per controller
/// type and per controller:
///
/// - global: the `<system name="default">` section holds the global MAME
///   controls (the system-wide assignments from MAMEMappingConfig, the
///   guns' layouts, then the global port overrides) and applies to
///   every game launched with the file;
/// - per game: one `<system name="<rom>">` section per override in the
///   game mapping store (MAME layers named systems over default, port by
///   port, so a port the game does not list keeps the global row);
/// - per controller type: light guns bind GUNCODE devices (the IOHID
///   lightgun provider registers each OmniEmuGunHID virtual mouse as its
///   own lightgun), fight sticks and gamepads bind JOYCODE devices with
///   the matching port sets;
/// - per controller: each player slot binds its own GUNCODE_<n> /
///   JOYCODE_<n> index, so USB enumeration order cannot shuffle players;
/// - per port: user port overrides (`MAMEPortOverrides`) replace the
///   generated sequence of a port or add ports OmniEmu does not generate;
/// - per pad: players who chose a pad (`MAMEPadPorts`) get its layout for
///   the launched game instead of the generated gamepad rows, below any
///   port override. `<mapdevice>` pins each pad to its joystick number.
///
/// Precedence inside a game section, lowest first: rows regenerated for
/// the kinds the game reassigns, the global port overrides of those same
/// ports (an explicit global choice beats a generated row), then the
/// game's own port overrides.
///
/// The file is written idempotently into the MAME ctrlr directory and
/// passed via `-ctrlr omniemu` for launches whose controller kinds
/// participate in the mapping system, so unmapped games keep whatever
/// ctrlr mame.ini configures.
enum MAMECtrlrConfig {
    static let ctrlrName = "omniemu"

    /// Names from the two-gun-only era and from when the app was called
    /// Mamer; removed when found so a stale file never outlives its contents.
    static let legacyCtrlrNames = ["mamer-guns", "mamer"]

    /// Writes the ctrlr file when missing or changed, and removes the
    /// legacy files. Returns the file URL on success (written or already
    /// current), nil on failure.
    @discardableResult
    static func ensure(
        in mameDirectory: URL,
        system: MAMEMappingConfig = MAMEMappingConfig(),
        games: [String: MAMEGameMapping] = [:],
        guns: [Int: GunLayout] = [:],
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        pads: MAMEPadPorts = .none,
        fileSystem: FileSystem
    ) -> URL? {
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        let url = ctrlrDir.appendingPathComponent("\(ctrlrName).cfg")
        let content = Self.contents(
            system: system,
            games: games,
            guns: guns,
            globalPorts: globalPorts,
            pads: pads
        )
        do {
            try fileSystem.createDirectory(at: ctrlrDir, withIntermediateDirectories: true)
            if let existingData = try? fileSystem.readData(from: url),
               String(data: existingData, encoding: .utf8) == content {
                removeLegacyFiles(in: ctrlrDir, fileSystem: fileSystem)
                return url
            }
            guard let data = content.data(using: .utf8) else { return nil }
            try fileSystem.writeData(data, to: url, options: Data.WritingOptions.atomic)
            removeLegacyFiles(in: ctrlrDir, fileSystem: fileSystem)
            NSLog("OmniEmu ctrlr file written: %@", url.path)
            return url
        } catch {
            NSLog("OmniEmu ctrlr write failed: %@", error.localizedDescription)
            return nil
        }
    }

    private static func removeLegacyFiles(in ctrlrDir: URL, fileSystem: FileSystem) {
        for name in legacyCtrlrNames {
            let legacy = ctrlrDir.appendingPathComponent("\(name).cfg", isDirectory: false)
            guard fileSystem.fileExists(atPath: legacy.path) else { continue }
            try? fileSystem.removeItem(at: legacy)
        }
    }

    /// The controller kinds a system section carries, in output order.
    private static let sectionKinds: [ControllerKind] = [.lightGun, .fightPad, .gamepad]

    /// Button count of the stick-style kinds (fight stick six, gamepad
    /// eight); light guns build their ports from the guns' layouts.
    private static let stickButtons: [ControllerKind: ClosedRange<Int>] = [
        .fightPad: 1...6,
        .gamepad: 1...8,
    ]

    /// The ctrlr XML. The default system carries every mapped kind's
    /// system-wide assignment plus the global port overrides; each named
    /// system repeats only the kinds and ports that game overrides, and
    /// MAME layers them over the default.
    static func contents(
        system: MAMEMappingConfig,
        games: [String: MAMEGameMapping],
        guns: [Int: GunLayout] = [:],
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        pads: MAMEPadPorts = .none
    ) -> String {
        let defaultPorts = generatedPorts(
            assignments: sectionKinds.reduce(into: [:]) { $0[$1] = system.assignment(for: $1) },
            guns: guns
        )
        var sections: [String] = [systemSection(
            name: "default",
            pins: pads.pins,
            ports: layer(layer(defaultPorts, with: pads, addingNewPorts: true), with: globalPorts, addingNewPorts: true)
        )]
        for (name, mapping) in games.sorted(by: { $0.key < $1.key }) where !mapping.isEmpty {
            let regenerated = generatedPorts(
                assignments: sectionKinds.reduce(into: [:]) { $0[$1] = mapping.assignment(for: $1) },
                guns: guns
            )
            let withPads = layer(regenerated, with: pads, addingNewPorts: false)
            let withGlobal = layer(withPads, with: globalPorts, addingNewPorts: false)
            sections.append(systemSection(
                name: name,
                ports: layer(withGlobal, with: mapping.ports, addingNewPorts: true)
            ))
        }
        return """
        <?xml version="1.0"?>
        <!-- OmniEmu-generated controller mapping. Light guns drive the
             light-gun ports through GUNCODE_<n> (one IOHID lightgun
             device per gun) and JOYCODE_<n> (their other buttons); fight
             sticks and gamepads drive joystick and button ports through
             JOYCODE_<n>.
             The "default" system holds the global MAME controls from
             Preferences; named systems hold per-game overrides (devices and ports) from the game's Get Info panel.
             A port a game does not list keeps the default system's row.
             Edit this file only to inspect — OmniEmu rewrites it on the
             next launch. -->
        <mameconfig version="10">
        \(sections.joined(separator: "\n"))
        </mameconfig>
        """
    }

    /// One port row of a system section.
    private struct Port {
        let type: String
        let sequence: String
        /// Generated for whichever pad MAME finds; gives way to a pad the
        /// player chose.
        var isForAnyPad = false
        /// What moves an analog port step by step; nil leaves MAME's own.
        var decrement: String?
        var increment: String?
    }

    /// One `<system>` section holding the given port rows.
    private static func systemSection(name: String, pins: [MAMEPadPorts.Pin] = [], ports: [Port]) -> String {
        let devices = pins.map {
            "            <mapdevice device=\"\(escapeAttribute($0.device))\" controller=\"JOYCODE_\($0.joystick)\" />"
        }
        return """
            <system name="\(escapeAttribute(name))">
                <input>
        \((devices + ports.map { indentPort(render($0)) }).joined(separator: "\n"))
                </input>
            </system>
        """
    }

    /// The players' pads layered over generated rows. A port can be
    /// generated once per controller kind, and MAME keeps only the last
    /// row it reads, so each port becomes one row holding all of them.
    private static func layer(_ ports: [Port], with pads: MAMEPadPorts, addingNewPorts: Bool) -> [Port] {
        var layered: [Port] = []
        var done: Set<String> = []
        for port in ports where !done.contains(port.type) {
            done.insert(port.type)
            let same = ports.filter { $0.type == port.type }
            let others = same.reduce(MAMEInputAlternatives()) { all, port in
                let own = MAMEInputAlternatives(port.sequence)
                return all.adding(port.isForAnyPad ? own.withoutJoysticks : own)
            }
            let sequence = pads.sequence(forPort: port.type, besides: others)
                ?? same.reduce(MAMEInputAlternatives()) { $0.adding(MAMEInputAlternatives($1.sequence)) }.sequence
            layered.append(Port(type: port.type, sequence: sequence))
        }
        guard addingNewPorts else { return layered }
        layered += pads.analogRows.map {
            Port(
                type: $0.port, sequence: $0.standard.sequence,
                decrement: $0.decrement?.sequence, increment: $0.increment?.sequence
            )
        }
        return layered + pads.portTypes.filter { !done.contains($0) }.compactMap { type in
            pads.sequence(forPort: type, besides: MAMEInputAlternatives()).map { Port(type: type, sequence: $0) }
        }
    }

    /// Port overrides layered over generated rows: an overridden port
    /// keeps its place and takes the override's sequence; with
    /// `addingNewPorts`, overridden ports the rows lack are appended in
    /// port order. Without it, only ports already present change (a game
    /// section re-applies the global overrides to the rows it regenerated,
    /// and inherits the rest from the default section).
    private static func layer(_ ports: [Port], with overrides: MAMEPortOverrides, addingNewPorts: Bool) -> [Port] {
        var layered = ports.map { port in
            overrides[port.type].map { Port(type: port.type, sequence: $0) } ?? port
        }
        guard addingNewPorts else { return layered }
        let present = Set(ports.map(\.type))
        for entry in overrides.sorted where !present.contains(entry.port) {
            layered.append(Port(type: entry.port, sequence: entry.sequence))
        }
        return layered
    }

    /// The rows OmniEmu generates for the given kinds. A kind missing from
    /// `assignments` gets no rows (in a game section it inherits the
    /// default system's bindings).
    private static func generatedPorts(
        assignments: [ControllerKind: MAMEDeviceAssignment],
        guns: [Int: GunLayout]
    ) -> [Port] {
        var ports: [Port] = []
        for kind in sectionKinds {
            guard let assignment = assignments[kind] else { continue }
            if kind == .lightGun {
                ports += lightGunPorts(assignment: assignment, guns: guns)
            } else if let buttons = stickButtons[kind] {
                ports += [1, 2].flatMap { stickPorts(assignment: assignment, player: $0, buttons: buttons) }.map {
                    Port(type: $0.type, sequence: $0.sequence, isForAnyPad: true)
                }
            }
        }
        return ports
    }

    // MARK: - Light guns

    /// Inputs of the arcade gun in the order they are written, with the
    /// port each works for one player.
    private static func gunPorts(player: Int) -> [(input: String, port: String)] {
        [
            ("trigger", "P\(player)_BUTTON1"), ("button_2", "P\(player)_BUTTON2"), ("button_3", "P\(player)_BUTTON3"),
            ("button_start", "START\(player)"), ("button_coin", "COIN\(player)"),
        ]
    }

    /// Light gun ports: each gun is a MAME lightgun device (registered
    /// by the IOHID provider from the OmniEmuGunHID virtual mice), and the
    /// device index is the GUNCODE number. Aim axes are always bound.
    private static func lightGunPorts(assignment: MAMEDeviceAssignment, guns: [Int: GunLayout]) -> [Port] {
        [(1, assignment.player1Index), (2, assignment.player2Index)].flatMap { player, gunIndex -> [Port] in
            let layout = guns[player] ?? .standard(ConsoleGunCatalog.arcadeKey)
            let buttons = gunPorts(player: player).compactMap { input, port -> Port? in
                let codes = layout.buttons(for: input).map { gunCode(for: $0, player: player, gunIndex: gunIndex) }
                return codes.isEmpty ? nil : Port(type: port, sequence: codes.joined(separator: " OR "))
            }
            return [
                Port(type: "P\(player)_LIGHTGUN_X", sequence: "GUNCODE_\(gunIndex)_X"),
                Port(type: "P\(player)_LIGHTGUN_Y", sequence: "GUNCODE_\(gunIndex)_Y"),
            ] + buttons + usualStartAndCoin(player: player).filter { usual in buttons.contains { $0.type == usual.type } }
        }
    }

    /// The gun's virtual mouse has three of its buttons, its virtual stick
    /// all of them.
    private static func gunCode(for button: GunPadButton, player: Int, gunIndex: Int) -> String {
        switch button {
        case .faceSouth: return "GUNCODE_\(gunIndex)_BUTTON1"
        case .faceEast: return "GUNCODE_\(gunIndex)_BUTTON2"
        case .faceWest: return "GUNCODE_\(gunIndex)_BUTTON3"
        default: return MAMEPadCode.code(for: .control(button.control), joystick: MAMEGunJoysticks.stick(slot: player))
        }
    }

    /// MAME's own inputs for ports nothing but the guns writes, which a row
    /// would otherwise take away.
    private static func usualStartAndCoin(player: Int) -> [Port] {
        [("START\(player)", player, "START"), ("COIN\(player)", player + 4, "SELECT")].map { type, key, button in
            Port(type: type, sequence: "KEYCODE_\(key) OR JOYCODE_\(player)_\(button)", isForAnyPad: true)
        }
    }

    // MARK: - Fight sticks and gamepads

    /// Fight stick and gamepad ports: analog stick axes read as switch
    /// inputs, plus the button row. Keyboard defaults join the sequence
    /// with OR where MAME ships them, so desktop play keeps working.
    private static func stickPorts(
        assignment: MAMEDeviceAssignment,
        player: Int,
        buttons: ClosedRange<Int>
    ) -> [Port] {
        let joy = player == 1 ? assignment.player1Index : assignment.player2Index
        let p = "P\(player)"
        var ports: [Port] = [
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

    private static func port(type: String, sequence: String) -> Port {
        Port(type: type, sequence: sequence)
    }

    private static func render(_ port: Port) -> String {
        let steps = [("decrement", port.decrement), ("increment", port.increment)].compactMap { kind, sequence in
            sequence.map { "\n            <newseq type=\"\(kind)\">\(escapeText($0))</newseq>" }
        }.joined()
        return """
        <port type="\(escapeAttribute(port.type))">
                    <newseq type="standard">\(escapeText(port.sequence))</newseq>\(steps)
                </port>
        """
    }

    /// Indents a multi-line port block one level for its input section.
    private static func indentPort(_ portXML: String) -> String {
        portXML.components(separatedBy: "\n")
            .map { "        \($0)" }
            .joined(separator: "\n")
    }

    private static func escapeText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapeAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
