import Foundation
import GunCalibrationLib

/// Writes the MAME controller file that pins each player slot to a
/// physical controller, layered per system, per game, per controller
/// type and per controller:
///
/// - global: the `<system name="default">` section holds the global MAME
///   controls (the system-wide assignments from MAMEMappingConfig, the
///   Reaper bindings, then the global port overrides) and applies to
///   every game launched with the file;
/// - per game: one `<system name="<rom>">` section per override in the
///   game mapping store (MAME layers named systems over default, port by
///   port, so a port the game does not list keeps the global row);
/// - per controller type: light guns bind GUNCODE devices (the IOHID
///   lightgun provider registers each MamerGunHID virtual mouse as its
///   own lightgun), fight sticks and gamepads bind JOYCODE devices with
///   the matching port sets;
/// - per controller: each player slot binds its own GUNCODE_<n> /
///   JOYCODE_<n> index, so USB enumeration order cannot shuffle players;
/// - per port: user port overrides (`MAMEPortOverrides`) replace the
///   generated sequence of a port or add ports Mamer does not generate;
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
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        pads: MAMEPadPorts = .none,
        fileSystem: FileSystem = DefaultFileSystem()
    ) -> URL? {
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        let url = ctrlrDir.appendingPathComponent("\(ctrlrName).cfg")
        let content = Self.contents(
            system: system,
            games: games,
            reaperBindings: reaperBindings,
            globalPorts: globalPorts,
            pads: pads
        )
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

    /// The controller kinds a system section carries, in output order.
    private static let sectionKinds: [ControllerKind] = [.lightGun, .fightPad, .gamepad]

    /// Button count of the stick-style kinds (fight stick six, gamepad
    /// eight); light guns build their ports from the Reaper controls.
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
        reaperBindings: ReaperBindingConfig = ReaperBindingConfig(),
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        pads: MAMEPadPorts = .none
    ) -> String {
        let defaultPorts = generatedPorts(
            assignments: sectionKinds.reduce(into: [:]) { $0[$1] = system.assignment(for: $1) },
            gunSticks: system.gunSticks,
            reaperBindings: reaperBindings
        )
        var sections: [String] = [systemSection(
            name: "default",
            pins: pads.pins,
            ports: layer(layer(defaultPorts, with: pads, addingNewPorts: true), with: globalPorts, addingNewPorts: true)
        )]
        for (name, mapping) in games.sorted(by: { $0.key < $1.key }) where !mapping.isEmpty {
            let regenerated = generatedPorts(
                assignments: sectionKinds.reduce(into: [:]) { $0[$1] = mapping.assignment(for: $1) },
                gunSticks: system.gunSticks,
                reaperBindings: reaperBindings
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
        <!-- Mamer-generated controller mapping. Light guns drive the
             light-gun ports through GUNCODE_<n> (one IOHID lightgun
             device per gun); fight sticks and gamepads drive joystick
             and button ports through JOYCODE_<n>.
             The "default" system holds the global MAME controls from
             Preferences > Controllers; named systems hold per-game
             overrides (devices and ports) from the game's Get Info panel.
             A port a game does not list keeps the default system's row.
             Edit this file only to inspect — Mamer rewrites it on the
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
    /// row it reads, so a pad's port becomes one row holding all of them.
    private static func layer(_ ports: [Port], with pads: MAMEPadPorts, addingNewPorts: Bool) -> [Port] {
        var layered: [Port] = []
        var done: Set<String> = []
        for port in ports where !done.contains(port.type) {
            let others = ports.filter { $0.type == port.type }.reduce(MAMEInputAlternatives()) { all, port in
                let own = MAMEInputAlternatives(port.sequence)
                return all.adding(port.isForAnyPad ? own.withoutJoysticks : own)
            }
            if let sequence = pads.sequence(forPort: port.type, besides: others) {
                done.insert(port.type)
                layered.append(Port(type: port.type, sequence: sequence))
            } else {
                layered.append(port)
            }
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

    /// The rows Mamer generates for the given kinds. A kind missing from
    /// `assignments` gets no rows (in a game section it inherits the
    /// default system's bindings).
    private static func generatedPorts(
        assignments: [ControllerKind: MAMEDeviceAssignment],
        gunSticks: MAMEDeviceAssignment?,
        reaperBindings: ReaperBindingConfig
    ) -> [Port] {
        var ports: [Port] = []
        for kind in sectionKinds {
            guard let assignment = assignments[kind] else { continue }
            if kind == .lightGun {
                ports += lightGunPorts(assignment: assignment, gunSticks: gunSticks, reaperBindings: reaperBindings)
            } else if let buttons = stickButtons[kind] {
                ports += [1, 2].flatMap { stickPorts(assignment: assignment, player: $0, buttons: buttons) }.map {
                    Port(type: $0.type, sequence: $0.sequence, isForAnyPad: true)
                }
            }
        }
        return ports
    }

    // MARK: - Light guns

    /// How one Reaper button control reaches MAME when the user has not
    /// rebound it. Controls outside `gunButtonControls` (slide, d-pad,
    /// stick) have no default port and no sequence of their own.
    private struct GunButtonControl {
        /// Catalog token (`GunTargetCatalog.mame`) the control drives.
        let defaultPort: String?
        /// Mouse button of the gun's GUNCODE device that fires it, for
        /// controls that arrive as mouse buttons.
        let mouseButton: UInt32?
        /// Button of the gun's virtual stick (JOYCODE device) that fires
        /// it, for key-based controls. The dext maps the front-barrel
        /// key to B4 and the rear-barrel key to B5
        /// (MamerGunRealDevice::decodeKeyboardReport).
        let stickButton: Int?
    }

    /// Default routing per control id: trigger BUTTON1, side button and
    /// foot pedal BUTTON2 (Time Crisis names BUTTON2 "Pedal"), magazine
    /// BUTTON3, front barrel START (START1 on the P1 gun, START2 on the
    /// P2 gun). The rear barrel defaults to no port.
    private static let gunButtonControls: [String: GunButtonControl] = [
        "trigger": GunButtonControl(defaultPort: "BUTTON1", mouseButton: 1, stickButton: nil),
        "sideButton": GunButtonControl(defaultPort: "BUTTON2", mouseButton: 2, stickButton: nil),
        "magazineButton": GunButtonControl(defaultPort: "BUTTON3", mouseButton: 3, stickButton: nil),
        "reloadButton": GunButtonControl(defaultPort: "START", mouseButton: nil, stickButton: 4),
        "auxHoldButton": GunButtonControl(defaultPort: nil, mouseButton: nil, stickButton: 5),
    ]

    /// The mouse buttons a captured raw input can name on a GUNCODE device.
    private static let gunMouseButtons: ClosedRange<UInt32> = 1...3

    /// Catalog tokens that keep one port name for both players
    /// (`P<n>_<token>`).
    private static let sharedPortTokens: Set<String> = ["BUTTON1", "BUTTON2", "BUTTON3", "SERVICE1", "TILT"]

    /// Catalog tokens paired by player (`P<n>_<token><n>`): START becomes
    /// P1_START1 / P2_START2, COIN becomes P1_COIN1 / P2_COIN2.
    private static let numberedPortTokens: Set<String> = ["START", "COIN"]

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
    ) -> [Port] {
        let guns = [
            (player: 1, gunIndex: assignment.player1Index, stickIndex: gunSticks?.player1Index),
            (player: 2, gunIndex: assignment.player2Index, stickIndex: gunSticks?.player2Index),
        ]
        var ports: [Port] = []
        for gun in guns {
            ports.append(port(type: "P\(gun.player)_LIGHTGUN_X", sequence: "GUNCODE_\(gun.gunIndex)_X"))
            ports.append(port(type: "P\(gun.player)_LIGHTGUN_Y", sequence: "GUNCODE_\(gun.gunIndex)_Y"))
            let sequences = buttonSequences(
                gunIndex: gun.gunIndex,
                stickIndex: gun.stickIndex,
                reaperBindings: reaperBindings
            )
            for token in GunTargetCatalog.mame.map(\.token) {
                guard let sequence = sequences[token],
                      let portName = portName(forToken: token, player: gun.player) else { continue }
                ports.append(port(type: portName, sequence: sequence))
            }
        }
        return ports
    }

    /// Catalog token to sequence for one gun. The effective target of a
    /// control is the user's rebinding, else its default port; an
    /// explicitly unbound control ("" token) is skipped. A port keeps the
    /// first control's sequence.
    private static func buttonSequences(
        gunIndex: Int,
        stickIndex: Int?,
        reaperBindings: ReaperBindingConfig
    ) -> [String: String] {
        var sequenceByToken: [String: String] = [:]
        for control in RS3ReaperProfile.controls {
            let binding = reaperBindings.binding(for: control.id)
            let routing = gunButtonControls[control.id]
            let target = binding?.target(forBackend: BackendID.mame) ?? routing?.defaultPort
            guard let target, !target.isEmpty, sequenceByToken[target] == nil else { continue }
            guard let sequence = buttonSequence(
                binding: binding,
                routing: routing,
                gunIndex: gunIndex,
                stickIndex: stickIndex
            ) else { continue }
            sequenceByToken[target] = sequence
        }
        return sequenceByToken
    }

    /// The input sequence one control fires: a captured mouse button wins
    /// (a button outside the gun's range binds nothing), then the
    /// control's own mouse button, then its virtual-stick button.
    private static func buttonSequence(
        binding: ReaperControlBinding?,
        routing: GunButtonControl?,
        gunIndex: Int,
        stickIndex: Int?
    ) -> String? {
        if let raw = binding?.rawInput, raw.kind == .button {
            guard gunMouseButtons.contains(raw.usage) else { return nil }
            return "GUNCODE_\(gunIndex)_BUTTON\(raw.usage)"
        }
        if let mouseButton = routing?.mouseButton {
            return "GUNCODE_\(gunIndex)_BUTTON\(mouseButton)"
        }
        if let stickButton = routing?.stickButton, let stickIndex {
            return "JOYCODE_\(stickIndex)_BUTTON\(stickButton)"
        }
        return nil
    }

    /// MAME port name of a catalog token for one player; nil for tokens
    /// the catalog does not know.
    private static func portName(forToken token: String, player: Int) -> String? {
        if sharedPortTokens.contains(token) { return "P\(player)_\(token)" }
        if numberedPortTokens.contains(token) { return "P\(player)_\(token)\(player)" }
        return nil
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
