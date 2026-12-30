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

/// Input codes of the players' devices. Those of a gamepad are what MAME's
/// SDL game controller provider (its macOS default) gives a pad with analog triggers. Taken from `sdl_game_controller_device`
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

    /// What the SDL provider calls the numbered inputs of a joystick that
    /// is not a gamepad (`sdl_joystick_device`).
    private static func item(for input: JoystickInput) -> String {
        switch input {
        case .button(let number):
            return number < buttonItemCount ? "BUTTON\(number + 1)" : "ADDSW\(number - buttonItemCount + 1)"
        case .hat(let number, let direction):
            return "HAT\(number + 1)\(direction.rawValue.uppercased())"
        case .axis(let number, let span):
            let isLow = span == .negativeHalf || span == .fullInverted
            let side: String
            switch number {
            case 0: side = isLow ? "LEFT" : "RIGHT"
            case 1: side = isLow ? "UP" : "DOWN"
            default: side = isLow ? "NEG" : "POS"
            }
            return "\(axisItem(number))_\(side)_SWITCH"
        }
    }

    private static let buttonItemCount = 32
    private static let axisItems = ["XAXIS", "YAXIS", "ZAXIS", "RXAXIS", "RYAXIS", "RZAXIS", "SLIDER1", "SLIDER2"]

    private static func axisItem(_ number: Int) -> String {
        axisItems.indices.contains(number) ? axisItems[number] : "ADDAXIS\(number - axisItems.count + 1)"
    }

    /// The Mac's pointer, the only mouse MAME's SDL provider has
    /// (`sdl_mouse_module`), whichever player uses it.
    private static let mouse = "MOUSECODE_1"

    private static func item(for input: MouseInput) -> String {
        switch input {
        case .motion(let axis, let half):
            return "\(axis.rawValue)AXIS_\(MouseInput.direction(axis, half).rawValue.uppercased())_SWITCH"
        // SDL has the middle button second; MAME swaps it back.
        case .button(let number):
            return "BUTTON\(number + 1)"
        }
    }

    /// The code of one input; `joystick` is the MAME joystick number of
    /// a gamepad or joystick.
    static func code(for input: PadInput, joystick: Int) -> String {
        switch input {
        case .control(let control): return "JOYCODE_\(joystick)_\(item(for: control))"
        case .joystick(let numbered): return "JOYCODE_\(joystick)_\(item(for: numbered))"
        case .mouse(let mouse): return "\(Self.mouse)_\(item(for: mouse))"
        // MAME's own keyboard settings stand; never handed over.
        case .key: return "NONE"
        }
    }

    private static func code(for axis: AnalogAxis, joystick: Int) -> String {
        switch axis {
        case .pad(let axis): return "JOYCODE_\(joystick)_\(item(for: axis))"
        case .joystick(let number): return "JOYCODE_\(joystick)_\(axisItem(number))"
        case .mouse(let axis): return "\(mouse)_\(axis.rawValue)AXIS"
        }
    }

    private static func item(for axis: PadAxis) -> String {
        switch axis {
        case .leftX: return "XAXIS"
        case .leftY: return "YAXIS"
        case .rightX: return "ZAXIS"
        case .rightY: return "RZAXIS"
        case .leftTrigger: return "SLIDER1"
        case .rightTrigger: return "SLIDER2"
        }
    }

    /// A stick axis from end to end, for ports that rest in the middle, or
    /// all movement of the mouse one way and back.
    static func code(for axis: TwoWayBinding.Axis, joystick: Int) -> String {
        code(for: axis.axis, joystick: joystick) + (axis.isReversed ? "_REVERSE" : "")
    }

    /// A trigger or half a stick axis stretched to the whole range, or a
    /// real pedal's axis, which has it. Nil for buttons.
    static func pedalCode(for input: PadInput, joystick: Int) -> String? {
        if case .joystick(.axis(let number, let span)) = input, span.isWhole {
            return "JOYCODE_\(joystick)_\(axisItem(number))" + (span == .fullInverted ? "_REVERSE" : "")
        }
        // The mouse has no place where a pedal could rest.
        if case .mouse = input { return nil }
        return input.analog.map { axis, half in
            // Pulled triggers go negative.
            let isNegative = half == .negative || axis == .pad(.leftTrigger) || axis == .pad(.rightTrigger)
            return "\(code(for: axis, joystick: joystick))_\(isNegative ? "NEG" : "POS")"
        }
    }
}

/// A controller an arcade game can be played with, as MAME port types.
/// Adding one to `ConsoleControllerCatalog` for the arcade means adding a
/// value here.
struct MAMEPanel: Sendable {
    /// One analog control. MAME reads such a port three ways: "standard"
    /// follows an axis, "decrement" and "increment" move it while a button
    /// is held.
    struct Analog: Sendable {
        /// Port types without the player ("PADDLE"). Games differ in which
        /// they use for the same control, so it drives all of them.
        let ports: [String]
        /// `ConsoleInput` ids; no `decrease` for controls that go one way
        /// from rest.
        let decrease: String?
        let increase: String
        /// MAME's own inputs for these ports by player, which a controller
        /// file would otherwise take away.
        let defaults: [Defaults]

        struct Defaults: Sendable {
            var axis: String?
            var decrement: String?
            let increment: String
        }
    }

    /// Something pushed four ways that MAME reads as switches.
    struct Joystick: Sendable {
        /// What the ids of its four `ConsoleInput`s start with ("stick.").
        let inputs: String
        /// Port type without player and direction.
        let port: String
        /// MAME's own keys for the first player, where nothing else writes
        /// them.
        var keys: [ControlDirection: String] = [:]
    }

    var joysticks: [Joystick] = []
    let buttonCount: Int
    var analog: [Analog] = []

    static func panel(forController key: String) -> MAMEPanel {
        panels[key] ?? joystick
    }

    /// By `ConsoleControllerCatalog` key, but for the usual one.
    private static let panels = [
        ConsoleControllerCatalog.arcadeWheelKey: wheel,
        ConsoleControllerCatalog.arcadeClutchWheelKey: clutchWheel,
        ConsoleControllerCatalog.arcadeHandlebarsKey: handlebars,
        ConsoleControllerCatalog.arcadeFlightStickKey: flightStick,
        ConsoleControllerCatalog.arcadeYokeKey: yoke,
        ConsoleControllerCatalog.arcadeTwinSticksKey: twinSticks,
        ConsoleControllerCatalog.arcadeDanceStageKey: danceStage,
        ConsoleControllerCatalog.arcadeSpinnerKey: spinner,
        ConsoleControllerCatalog.arcadeTrackballKey: trackball,
    ]

    private static let stick = Joystick(inputs: "stick.", port: "JOYSTICK")

    static let joystick = MAMEPanel(joysticks: [stick], buttonCount: 6)

    /// Most driving games read the wheel as a paddle; those whose wheel
    /// turned without end read a dial, a few a positional switch or stick.
    static let wheel = MAMEPanel(buttonCount: 10, analog: [steering("steering")] + gasAndBrake)
    static let clutchWheel = MAMEPanel(
        buttonCount: 10,
        analog: wheel.analog + [pedal("PEDAL3", "pedal_clutch", ["SPACE", "Q", "ENTER", "ENTER_PAD"])]
    )

    /// They turn like a wheel. Bikes that can be pulled up (Enduro Racer)
    /// read a stick, and so does Paperboy.
    static let handlebars = MAMEPanel(
        buttonCount: 6, analog: [steering("bars"), upAndDown("bars", ["AD_STICK_Y"])] + gasAndBrake
    )

    /// A few games read switches where others read the stick's position.
    static let flightStick = MAMEPanel(joysticks: [stick], buttonCount: 6, analog: [
        sideways("stick", ["AD_STICK_X"]), upAndDown("stick", ["AD_STICK_Y"]),
        // The other players have no keys for it.
        Analog(
            ports: ["AD_STICK_Z"], decrease: "throttle.up", increase: "throttle.down",
            defaults: [.init(decrement: "KEYCODE_A", increment: "KEYCODE_Z")]
        ),
        // Wing War and others have a throttle that springs back.
        pedal("PEDAL", "throttle.up", ["LCONTROL", "A", "RCONTROL", "0_PAD"]),
    ])

    static let yoke = MAMEPanel(buttonCount: 4, analog: [
        sideways("yoke", ["AD_STICK_X"]), upAndDown("yoke", ["AD_STICK_Y"]),
    ])

    /// Tanks drive with these as well, one per track.
    static let twinSticks = MAMEPanel(joysticks: [
        Joystick(
            inputs: "stick_left.", port: "JOYSTICKLEFT",
            keys: [.up: "KEYCODE_E", .down: "KEYCODE_D", .left: "KEYCODE_S", .right: "KEYCODE_F"]
        ),
        Joystick(
            inputs: "stick_right.", port: "JOYSTICKRIGHT",
            keys: [.up: "KEYCODE_I", .down: "KEYCODE_K", .left: "KEYCODE_J", .right: "KEYCODE_L"]
        ),
    ], buttonCount: 4)

    /// The arrows are a joystick to MAME that can be pushed left and right
    /// at once.
    static let danceStage = MAMEPanel(joysticks: [Joystick(inputs: "dpad_", port: "JOYSTICK")], buttonCount: 6)

    /// A knob, and the joystick many such panels have beside it (Tron).
    /// MAME tells knobs that turn without end (dials), ones with a stop at
    /// each side (paddles) and ones that click into place (positional)
    /// apart, and those that move something up and down from those that
    /// move it sideways. A game has one of these per player, but for a few
    /// such as 720°, whose second port then needs an override.
    static let spinner = MAMEPanel(joysticks: [stick], buttonCount: 6, analog: [
        sideways("spinner", ["DIAL", "PADDLE", "POSITIONAL"]),
        Analog(
            ports: ["DIAL_V", "PADDLE_V", "POSITIONAL_V"], decrease: "spinner.left", increase: "spinner.right",
            defaults: upAndDownDefaults
        ),
    ])

    /// The few arcade games with a mouse take it for a trackball as well.
    static let trackball = MAMEPanel(buttonCount: 6, analog: [
        sideways("trackball", ["TRACKBALL_X", "MOUSE_X"]), upAndDown("trackball", ["TRACKBALL_Y", "MOUSE_Y"]),
    ])

    /// What MAME gives every port that moves left and right (inpttype.ipp).
    static let sidewaysDefaults = defaults(
        mouseAxis: "XAXIS", keys: [("LEFT", "RIGHT"), ("D", "G"), ("J", "L"), ("4_PAD", "6_PAD")]
    )
    /// The same for up and down.
    static let upAndDownDefaults = defaults(
        mouseAxis: "YAXIS", keys: [("UP", "DOWN"), ("R", "F"), ("I", "K"), ("8_PAD", "2_PAD")]
    )

    private static func defaults(mouseAxis: String, keys: [(String, String)]) -> [Analog.Defaults] {
        keys.enumerated().map {
            Analog.Defaults(
                axis: "MOUSECODE_\($0 + 1)_\(mouseAxis)", decrement: "KEYCODE_\($1.0)", increment: "KEYCODE_\($1.1)"
            )
        }
    }

    private static func sideways(_ control: String, _ ports: [String]) -> Analog {
        Analog(ports: ports, decrease: "\(control).left", increase: "\(control).right", defaults: sidewaysDefaults)
    }

    private static func upAndDown(_ control: String, _ ports: [String]) -> Analog {
        Analog(ports: ports, decrease: "\(control).up", increase: "\(control).down", defaults: upAndDownDefaults)
    }

    private static func steering(_ control: String) -> Analog {
        sideways(control, ["PADDLE", "DIAL", "POSITIONAL", "AD_STICK_X"])
    }

    private static let gasAndBrake = [
        pedal("PEDAL", "pedal_gas", ["LCONTROL", "A", "RCONTROL", "0_PAD"]),
        pedal("PEDAL2", "pedal_brake", ["LALT", "S", "RSHIFT", "DEL_PAD"]),
    ]

    private static func pedal(_ port: String, _ input: String, _ keys: [String]) -> Analog {
        Analog(ports: [port], decrease: nil, increase: input, defaults: keys.map { .init(increment: "KEYCODE_\($0)") })
    }
}

private extension MAMEPanel.Joystick {
    func port(_ direction: ControlDirection, player: Int) -> String {
        "P\(player)_\(port)_\(direction.rawValue.uppercased())"
    }
}

/// The three sequences of an analog port; nil leaves one as it is.
struct MAMEAnalogRow: Equatable, Sendable {
    let port: String
    let standard: MAMEInputAlternatives
    var decrement: MAMEInputAlternatives?
    var increment: MAMEInputAlternatives?

    /// - Parameter mouseIsTaken: whether some player uses the mouse. It is
    ///   theirs alone then, not also MAME's own input for this port.
    init(port: String, control: MAMEPanel.Analog, player: PlayerPad, joystick: Int, mouseIsTaken: Bool = false) {
        let defaults = control.defaults.indices.contains(player.player - 1) ? control.defaults[player.player - 1] : nil
        let up = player.inputs(for: control.increase)
        var axes: [String] = [], down: [PadInput] = [], held: [PadInput] = []
        if let decrease = control.decrease {
            let turn = TwoWayBinding(decrease: player.inputs(for: decrease), increase: up)
            axes = turn.axes.map { MAMEPadCode.code(for: $0, joystick: joystick) }
            down = turn.decrease
            held = turn.increase
        } else {
            axes = up.compactMap { MAMEPadCode.pedalCode(for: $0, joystick: joystick) }
            held = up.filter { MAMEPadCode.pedalCode(for: $0, joystick: joystick) == nil }
        }
        func buttons(_ controls: [PadInput], besides key: String?) -> MAMEInputAlternatives? {
            guard !controls.isEmpty else { return nil }
            return MAMEInputAlternatives(items: controls.map { MAMEPadCode.code(for: $0, joystick: joystick) } + [key].compactMap { $0 })
        }
        self.port = port
        standard = MAMEInputAlternatives(items: axes + [mouseIsTaken ? nil : defaults?.axis].compactMap { $0 })
        decrement = buttons(down, besides: defaults?.decrement)
        increment = buttons(held, besides: defaults?.increment)
    }
}

/// The joysticks the gun driver publishes, given numbers past any pad's:
/// the sticks to be bound by, the pads (meant for other emulators) to keep
/// them from pressing a player's buttons.
enum MAMEGunJoysticks {
    static let first = 13

    static func stick(slot: Int) -> Int {
        first + slot - GunSDLIdentity.slots.lowerBound
    }

    static var pins: [MAMEPadPorts.Pin] {
        GunSDLIdentity.slots.map { .init(device: GunSDLIdentity.stickGuid(slot: $0), joystick: stick(slot: $0)) }
            + GunSDLIdentity.slots.map {
                .init(device: GunSDLIdentity.padGuid(slot: $0), joystick: stick(slot: $0) + GunSDLIdentity.slots.count)
            }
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
    /// Ports that follow an axis.
    let analogRows: [MAMEAnalogRow]
    /// Options for the launch. MAME ignores the middle of every joystick
    /// axis and cuts off its ends, as thumbsticks need; on a wheel that is
    /// play in the steering, on a pedal a flat spot halfway. The mouse is
    /// off unless asked for.
    let launchArguments: [String]

    static let mouseOption = "-mouse"

    static let none = MAMEPadPorts(players: [])

    init(players: [PlayerPad]) {
        var free = Array(1..<MAMEGunJoysticks.first)
        var pins = MAMEGunJoysticks.pins
        var inputs: [String: MAMEInputAlternatives] = [:]
        var analogRows: [MAMEAnalogRow] = []
        let mouseIsTaken = players.contains(where: \.pad.reference.isMouse)
        for player in players {
            // The player's own number when it is free, so the file reads
            // naturally.
            let joystick = free.remove(at: free.firstIndex(of: player.player) ?? 0)
            if !player.pad.reference.isMouse { pins.append(Pin(device: player.pad.guid, joystick: joystick)) }
            let panel = MAMEPanel.panel(forController: player.controllerKey)
            for control in panel.analog {
                analogRows += control.ports.map {
                    MAMEAnalogRow(
                        port: "P\(player.player)_\($0)", control: control, player: player, joystick: joystick,
                        mouseIsTaken: mouseIsTaken
                    )
                }
            }
            for (input, port) in Self.ports(of: panel, player: player.player) {
                let codes = player.inputs(for: input).map { MAMEPadCode.code(for: $0, joystick: joystick) }
                // A mouse has few buttons: what it leaves out stays with
                // MAME's own inputs, such as the joystick beside a spinner.
                if codes.isEmpty, player.pad.reference.isMouse { continue }
                inputs[port] = MAMEInputAlternatives(items: codes)
            }
            for (port, key) in Self.keyboard(player: player.player, panel: panel) {
                inputs[port] = inputs[port]?.adding(MAMEInputAlternatives(key))
            }
        }
        self.pins = pins
        self.inputs = inputs
        self.analogRows = analogRows
        launchArguments = (players.contains(where: \.pad.reference.isJoystick)
            ? ["-joystick_deadzone", "0", "-joystick_saturation", "1"] : [])
            + (mouseIsTaken ? [Self.mouseOption] : [])
    }

    var portTypes: [String] { inputs.keys.sorted() }

    /// The sequence of a port some player's pad drives: the pad first (MAME
    /// drops what is beyond eight alternatives), then `others`. Nil for
    /// ports no pad drives.
    func sequence(forPort type: String, besides others: MAMEInputAlternatives) -> String? {
        inputs[type]?.adding(others).sequence
    }

    /// MAME port type per `ConsoleInput` id, for on-off inputs.
    private static func ports(of panel: MAMEPanel, player: Int) -> [String: String] {
        var ports: [String: String] = [:]
        for joystick in panel.joysticks {
            for direction in ControlDirection.allCases {
                ports[joystick.inputs + direction.rawValue] = joystick.port(direction, player: player)
            }
        }
        for button in 1...panel.buttonCount { ports["button_\(button)"] = "P\(player)_BUTTON\(button)" }
        // Start and coin ports carry the player as a suffix in MAME.
        ports["button_start"] = "START\(player)"
        ports["button_coin"] = "COIN\(player)"
        return ports
    }

    /// MAME's own keys for the ports OmniEmu does not otherwise write.
    private static func keyboard(player: Int, panel: MAMEPanel) -> [String: String] {
        // Players past the fourth have none: 5 to 8 are the coin keys.
        guard player <= 4 else { return [:] }
        var keys = ["START\(player)": "KEYCODE_\(player)", "COIN\(player)": "KEYCODE_\(player + 4)"]
        for joystick in panel.joysticks where player == 1 {
            for (direction, key) in joystick.keys { keys[joystick.port(direction, player: player)] = key }
        }
        return keys
    }
}
