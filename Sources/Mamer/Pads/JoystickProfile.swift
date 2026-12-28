import Foundation

/// What is known about a model of wheel or joystick: what its numbered
/// inputs are called and which of them a layout starts with. Adding a
/// model means adding a profile to `known`.
struct JoystickProfile: Sendable {
    /// The input that does each gamepad control's job. A console
    /// controller's usual layout is written for a gamepad and translated
    /// through this.
    var controls: [PadControl: JoystickInput] = [:]
    /// Inputs that do a job no gamepad control does, or another than it
    /// does on a gamepad, by `ConsoleInput` id.
    var consoleInputs: [String: JoystickInput] = [:]
    var names: [JoystickInput: String] = [:]
    /// Inputs no emulator can be told about; pushing them sets nothing.
    var unusable: Set<JoystickInput> = []

    static func profile(for model: JoystickModel) -> JoystickProfile {
        known[model] ?? unknown
    }

    /// The layout a console controller starts with on this device.
    /// - Parameter gamepad: the one it starts with on a gamepad.
    func bindings(translating gamepad: PadBindings) -> PadBindings {
        gamepad.reduce(into: [:]) { result, entry in
            if let own = consoleInputs[entry.key] {
                result[entry.key] = [.joystick(own)]
            } else {
                result[entry.key] = entry.value.compactMap { $0.padControl.flatMap { controls[$0] } }.map(PadInput.joystick)
            }
        }
    }

    /// A device nothing is known about. The first axis steers on every
    /// wheel and moves a joystick sideways. Which axes are pedals differs,
    /// and a wrong guess would hold one down, so they are left to the
    /// player.
    private static let unknown = JoystickProfile(controls: stick.merging(dpad) { _, new in new }.merging([
        .south: .button(0), .east: .button(1), .west: .button(2), .north: .button(3),
        .leftShoulder: .button(4), .rightShoulder: .button(5),
    ]) { _, new in new })

    private static let stick: [PadControl: JoystickInput] = [
        .leftStickLeft: .axis(0, .negativeHalf), .leftStickRight: .axis(0, .positiveHalf),
        .leftStickUp: .axis(1, .negativeHalf), .leftStickDown: .axis(1, .positiveHalf),
    ]

    private static let dpad: [PadControl: JoystickInput] = [
        .dpadUp: .hat(0, .up), .dpadDown: .hat(0, .down), .dpadLeft: .hat(0, .left), .dpadRight: .hat(0, .right),
    ]

    // MARK: - Logitech wheels

    /// Logitech's wheels as SDL's own driver for them (SDL_hidapi_lg4ff.c)
    /// numbers their inputs, by product. Buttons are the bits of the
    /// wheels' reports, whose meaning is in RPCS3's LogitechG27.cpp.
    private static let known: [JoystickModel: JoystickProfile] = [
        0xc24f: logitech(gas: 2, brake: 3, clutch: 1, extras: ["button_plus": 19, "button_minus": 20, "dial.right": 21, "dial.left": 22, "button_dial": 23], reverse: 18), // G29
        0xc29b: logitech(gas: 2, brake: 3, clutch: 1, extras: ["dial.right": 18, "dial.left": 19, "button_plus": 20, "button_minus": 21], reverse: 22), // G27
        0xc299: logitech(gas: 2, brake: 3, clutch: 1, reverse: 18), // G25
        0xc29a: logitech(gas: 1, brake: 2, extras: ["button_dial": 14, "button_plus": 15, "dial.right": 16, "dial.left": 17, "button_minus": 18]), // Driving Force GT
        0xc298: logitech(gas: 1, brake: 2), // Driving Force Pro
    ].reduce(into: SDLWiiRemote.profiles) { $0[JoystickModel(vendorID: 0x046d, productID: $1.key)] = $1.value }

    /// - Parameters:
    ///   - extras: button numbers per console input.
    ///   - reverse: the button of the shifter's reverse gear; gears 1 to 6
    ///     are buttons 12 to 17. Nil for wheels without the shifter.
    private static func logitech(
        gas: Int, brake: Int, clutch: Int? = nil, extras: [String: Int] = [:], reverse: Int? = nil
    ) -> JoystickProfile {
        // Pedals read highest when let go.
        let pedals = [("pedal_gas", String(localized: "Gas pedal"), gas), ("pedal_brake", String(localized: "Brake pedal"), brake)]
            + (clutch.map { [("pedal_clutch", String(localized: "Clutch pedal"), $0)] } ?? [])
        let gears = reverse.map { reverse in
            (1...6).map { ("gear_\($0)", String(localized: "Gear \($0)"), $0 + 11) } + [("gear_r", String(localized: "Reverse gear"), reverse)]
        } ?? []
        var profile = JoystickProfile(controls: dpad)
        func add(_ control: PadControl, _ input: JoystickInput, _ name: String) {
            profile.controls[control] = input
            profile.names[input] = name
        }
        add(.leftStickLeft, .axis(0, .negativeHalf), String(localized: "Wheel left"))
        add(.leftStickRight, .axis(0, .positiveHalf), String(localized: "Wheel right"))
        add(.rightTrigger, .axis(gas, .fullInverted), String(localized: "Gas pedal"))
        add(.leftTrigger, .axis(brake, .fullInverted), String(localized: "Brake pedal"))
        let buttons: [(PadControl, String)] = [
            (.south, String(localized: "Cross")), (.west, String(localized: "Square")),
            (.east, String(localized: "Circle")), (.north, String(localized: "Triangle")),
            (.rightShoulder, String(localized: "Right paddle")), (.leftShoulder, String(localized: "Left paddle")),
        ]
        for (number, button) in buttons.enumerated() { add(button.0, .button(number), button.1) }
        // Where a gamepad has run out of buttons, its right stick stands in.
        add(.rightStickRight, .button(6), "R2")
        add(.rightStickLeft, .button(7), "L2")
        add(.select, .button(8), String(localized: "Select"))
        add(.start, .button(9), String(localized: "Start"))
        add(.rightStickPress, .button(10), "R3")
        add(.leftStickPress, .button(11), "L3")
        for direction in ControlDirection.allCases {
            profile.names[.hat(0, direction)] = direction.label(of: String(localized: "D-pad"))
        }
        // The pedals do the triggers' work, so L2 and R2 are the buttons.
        profile.consoleInputs = ["trigger_right": .button(6), "trigger_left": .button(7)]
        for (id, name, axis) in pedals {
            profile.consoleInputs[id] = .axis(axis, .fullInverted)
            profile.names[.axis(axis, .fullInverted)] = name
        }
        for (id, name, button) in gears {
            profile.consoleInputs[id] = .button(button)
            profile.names[.button(button)] = name
        }
        for (id, button) in extras {
            profile.consoleInputs[id] = .button(button)
            profile.names[.button(button)] = extraNames[id]
        }
        return profile
    }

    private static let extraNames = [
        "button_plus": "+", "button_minus": "−", "button_dial": String(localized: "Dial press"),
        "dial.left": String(localized: "Dial left"), "dial.right": String(localized: "Dial right"),
    ]
}
