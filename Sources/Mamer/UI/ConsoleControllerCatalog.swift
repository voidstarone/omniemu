import Foundation

/// The original controller of every console: which model stands for it and
/// what its buttons are called. Handhelds are their own controller. Adding
/// a console means adding a row here and its model file.
///
/// Control ids are the model's own names for the controls, not `PadControl`
/// values: a console's buttons do not line up one to one with a gamepad's.
enum ConsoleControllerCatalog {
    struct Entry: Sendable {
        /// `ConsoleCatalog.Console` keys this controller belongs to, or a
        /// key of its own for a console's alternative controller.
        let consoleKeys: [String]
        let model: ControllerModelDescriptor
    }

    /// The controller to show for a console, or nil for an unknown console.
    static func controller(forConsoleKey key: String) -> ControllerModelDescriptor? {
        entries.first { $0.consoleKeys.contains(key) }?.model
    }

    /// The PlayStation's original controller, without sticks.
    static let digitalPlayStationKey = "psx-digital"

    /// Consoles that came with different controllers, the usual one first.
    /// The usual one goes by the console's own key. Keys are saved in
    /// layouts: do not rename them.
    private static let choices = ["psx": ["psx", digitalPlayStationKey]]

    /// Keys of the controllers a console can be played with.
    static func controllerKeys(forConsoleKey key: String) -> [String] {
        choices[key] ?? [key]
    }

    /// Whether a key is a console's other controller, not its usual one.
    static func isAlternative(_ controllerKey: String) -> Bool {
        choices.values.contains { $0.dropFirst().contains(controllerKey) }
    }

    private typealias Control = ControllerModelDescriptor.Control

    private static let topEdge = ControllerViewAngle(pitch: 50)
    /// Joysticks point straight at the viewer from the front, which hides
    /// their shape, so they rest tilted.
    private static let joystickRest = ControllerViewAngle(yaw: 25, pitch: 35)

    /// A control made of the one node it is named after.
    private static func control(_ id: String, _ label: String, _ angle: ControllerViewAngle? = nil) -> Control {
        Control(id: id, label: label, nodeNames: [id], viewAngle: angle)
    }

    private static func stick(_ id: String, _ label: String, pressable: Bool = false) -> Control {
        Control(id: id, label: label, nodeNames: [id], kind: pressable ? .pressableStick : .stick)
    }

    private static let dpad = [
        control("dpad_up", "D-pad up"), control("dpad_down", "D-pad down"),
        control("dpad_left", "D-pad left"), control("dpad_right", "D-pad right"),
    ]

    /// Buttons called what is printed on them: "A" is node `button_a`.
    private static func buttons(_ labels: String...) -> [Control] {
        labels.map { control("button_" + $0.lowercased(), $0) }
    }

    private static let playStationButtons = buttons("Cross", "Circle", "Square", "Triangle") + [
        control("shoulder_left", "L1", topEdge), control("shoulder_right", "R1", topEdge),
        control("trigger_left", "L2", topEdge), control("trigger_right", "R2", topEdge),
    ] + buttons("Select", "Start")

    private static let twinSticks = [
        stick("stick_left", "Left Stick", pressable: true), stick("stick_right", "Right Stick", pressable: true),
    ]

    private static let leftAndRightShoulders = [
        control("shoulder_left", "L", topEdge), control("shoulder_right", "R", topEdge),
    ]

    static let entries: [Entry] = [
        Entry(consoleKeys: ["arcade"], model: ControllerModelDescriptor(
            displayName: "Arcade Control Panel",
            resourceName: "pad_arcade",
            controls: [
                stick("stick", "Joystick"),
                control("button_1", "Button 1"),
                control("button_2", "Button 2"),
                control("button_3", "Button 3"),
                control("button_4", "Button 4"),
                control("button_5", "Button 5"),
                control("button_6", "Button 6"),
            ] + buttons("Start", "Coin"),
            restAngle: ControllerViewAngle(yaw: 20, pitch: 25)
        )),
        // Same shape and controls as the DualShock 2.
        Entry(consoleKeys: ["psx"], model: ControllerModelDescriptor(
            displayName: "DualShock (analog)",
            resourceName: "pad_ps2",
            controls: dpad + playStationButtons + buttons("Analog") + twinSticks
        )),
        Entry(consoleKeys: [digitalPlayStationKey], model: ControllerModelDescriptor(
            displayName: "PlayStation Controller (digital)",
            resourceName: "pad_psx",
            controls: dpad + playStationButtons
        )),
        Entry(consoleKeys: ["ps2"], model: ControllerModelDescriptor(
            displayName: "DualShock 2",
            resourceName: "pad_ps2",
            controls: dpad + playStationButtons + buttons("Analog") + twinSticks
        )),
        Entry(consoleKeys: ["ps3"], model: ControllerModelDescriptor(
            displayName: "DualShock 3",
            resourceName: "pad_ps3",
            controls: dpad + playStationButtons + buttons("PS") + twinSticks
        )),
        Entry(consoleKeys: ["psp"], model: ControllerModelDescriptor(
            displayName: "PSP",
            resourceName: "pad_psp",
            controls: dpad + [
                stick("stick", "Analog Nub"),
            ] + buttons("Cross", "Circle", "Square", "Triangle") + leftAndRightShoulders + buttons("Home", "Select", "Start")
        )),
        Entry(consoleKeys: ["nes"], model: ControllerModelDescriptor(
            displayName: "NES Controller",
            resourceName: "pad_nes",
            controls: dpad + buttons("Select", "Start", "B", "A")
        )),
        Entry(consoleKeys: ["snes"], model: ControllerModelDescriptor(
            displayName: "Super Nintendo Controller",
            resourceName: "pad_snes",
            controls: dpad + buttons("B", "A", "Y", "X") + leftAndRightShoulders + buttons("Select", "Start")
        )),
        Entry(consoleKeys: ["n64"], model: ControllerModelDescriptor(
            displayName: "Nintendo 64 Controller",
            resourceName: "pad_n64",
            controls: [
                stick("stick", "Control Stick"),
            ] + dpad + buttons("A", "B") + [
                control("button_c_up", "C up"),
                control("button_c_down", "C down"),
                control("button_c_left", "C left"),
                control("button_c_right", "C right"),
                control("button_z", "Z", ControllerViewAngle(yaw: 180)),
            ] + leftAndRightShoulders + buttons("Start")
        )),
        Entry(consoleKeys: ["gamecube"], model: ControllerModelDescriptor(
            displayName: "GameCube Controller",
            resourceName: "pad_gamecube",
            controls: [
                stick("stick_left", "Control Stick"),
                stick("stick_right", "C Stick"),
            ] + dpad + buttons("A", "B", "X", "Y") + [
                control("button_z", "Z", topEdge),
                control("trigger_left", "L", ControllerViewAngle(pitch: 60)),
                control("trigger_right", "R", ControllerViewAngle(pitch: 60)),
                control("button_start", "Start/Pause"),
            ]
        )),
        Entry(consoleKeys: ["wii"], model: ControllerModelDescriptor(
            displayName: "Wii Remote and Nunchuk",
            resourceName: "pad_wii",
            controls: dpad + buttons("A") + [
                control("button_b", "B", ControllerViewAngle(yaw: 180)),
                control("button_minus", "−"),
            ] + buttons("Home") + [
                control("button_plus", "+"),
            ] + buttons("1", "2") + [
                stick("stick", "Nunchuk Stick"),
                control("button_c", "C", ControllerViewAngle(yaw: 180, pitch: 35)),
                control("button_z", "Z", ControllerViewAngle(yaw: 180, pitch: 20)),
            ]
        )),
        Entry(consoleKeys: ["gb"], model: ControllerModelDescriptor(
            displayName: "Game Boy",
            resourceName: "pad_gb",
            controls: dpad + buttons("A", "B", "Select", "Start")
        )),
        Entry(consoleKeys: ["gbc"], model: ControllerModelDescriptor(
            displayName: "Game Boy Color",
            resourceName: "pad_gbc",
            controls: dpad + buttons("A", "B", "Select", "Start")
        )),
        Entry(consoleKeys: ["gba"], model: ControllerModelDescriptor(
            displayName: "Game Boy Advance",
            resourceName: "pad_gba",
            controls: dpad + buttons("A", "B", "Select", "Start") + leftAndRightShoulders
        )),
        Entry(consoleKeys: ["sg1000"], model: ControllerModelDescriptor(
            displayName: "SG-1000 Joystick (SJ-200)",
            resourceName: "pad_sg1000",
            controls: [
                stick("stick", "Joystick"),
                control("button_1", "Left button (1)", ControllerViewAngle(yaw: 50)),
                control("button_2", "Right button (2)", ControllerViewAngle(yaw: -50)),
            ],
            restAngle: joystickRest
        )),
        Entry(consoleKeys: ["sms"], model: ControllerModelDescriptor(
            displayName: "Master System Control Pad",
            resourceName: "pad_sms",
            controls: dpad + [
                control("button_1", "1 / Start"),
            ] + buttons("2")
        )),
        Entry(consoleKeys: ["genesis"], model: ControllerModelDescriptor(
            displayName: "Sega Genesis Three-Button Pad",
            resourceName: "pad_genesis",
            controls: dpad + buttons("A", "B", "C", "Start")
        )),
        Entry(consoleKeys: ["segacd"], model: ControllerModelDescriptor(
            displayName: "Sega Genesis Six-Button Pad",
            resourceName: "pad_segacd",
            controls: dpad + buttons("A", "B", "C", "X", "Y", "Z", "Start") + [
                control("button_mode", "Mode", topEdge),
            ]
        )),
        Entry(consoleKeys: ["saturn"], model: ControllerModelDescriptor(
            displayName: "Sega Saturn Pad",
            resourceName: "pad_saturn",
            controls: dpad + buttons("A", "B", "C", "X", "Y", "Z") + leftAndRightShoulders + buttons("Start")
        )),
        Entry(consoleKeys: ["dreamcast"], model: ControllerModelDescriptor(
            displayName: "Dreamcast Controller",
            resourceName: "pad_dreamcast",
            controls: [
                stick("stick", "Analog Stick"),
            ] + dpad + buttons("A", "B", "X", "Y") + [
                control("trigger_left", "L trigger", ControllerViewAngle(pitch: 75)),
                control("trigger_right", "R trigger", ControllerViewAngle(pitch: 75)),
            ] + buttons("Start")
        )),
        Entry(consoleKeys: ["gamegear"], model: ControllerModelDescriptor(
            displayName: "Game Gear",
            resourceName: "pad_gamegear",
            controls: dpad + buttons("1", "2", "Start")
        )),
        Entry(consoleKeys: ["pce", "pcenginecd"], model: ControllerModelDescriptor(
            displayName: "TurboGrafx-16 TurboPad",
            resourceName: "pad_pce",
            controls: dpad + buttons("I", "II") + [
                control("button_turbo_i", "Turbo I"),
                control("button_turbo_ii", "Turbo II"),
            ] + buttons("Select", "Run")
        )),
        Entry(consoleKeys: ["a2600"], model: ControllerModelDescriptor(
            displayName: "Atari 2600 Joystick (CX40)",
            resourceName: "pad_a2600",
            controls: [
                Control(id: "stick", label: "Joystick", nodeNames: ["stick", "boot"], kind: .stick),
            ] + buttons("Fire"),
            restAngle: joystickRest
        )),
        Entry(consoleKeys: ["a5200"], model: ControllerModelDescriptor(
            displayName: "Atari 5200 Controller (CX52)",
            resourceName: "pad_a5200",
            controls: [
                Control(id: "stick", label: "Joystick", nodeNames: ["stick", "boot"], kind: .stick),
                control("button_fire_upper_left", "Upper Fire (left)", ControllerViewAngle(yaw: 55, pitch: 10)),
                control("button_fire_lower_left", "Lower Fire (left)", ControllerViewAngle(yaw: 55, pitch: 10)),
                control("button_fire_upper_right", "Upper Fire (right)", ControllerViewAngle(yaw: -55, pitch: 10)),
                control("button_fire_lower_right", "Lower Fire (right)", ControllerViewAngle(yaw: -55, pitch: 10)),
            ] + buttons("Start", "Pause", "Reset", "1", "2", "3", "4", "5", "6", "7", "8", "9") + [
                control("button_star", "*"),
            ] + buttons("0") + [
                control("button_hash", "#"),
            ],
            restAngle: joystickRest
        )),
        Entry(consoleKeys: ["a7800"], model: ControllerModelDescriptor(
            displayName: "Atari 7800 ProLine Joystick (CX24)",
            resourceName: "pad_a7800",
            controls: [
                stick("stick", "Joystick"),
                control("button_left", "Left Fire", ControllerViewAngle(yaw: 45, pitch: 10)),
                control("button_right", "Right Fire", ControllerViewAngle(yaw: -45, pitch: 10)),
            ],
            restAngle: joystickRest
        )),
        Entry(consoleKeys: ["lynx"], model: ControllerModelDescriptor(
            displayName: "Atari Lynx",
            resourceName: "pad_lynx",
            controls: dpad + [
                Control(id: "button_a", label: "A", nodeNames: ["button_a_upper", "button_a_lower"]),
                Control(id: "button_b", label: "B", nodeNames: ["button_b_upper", "button_b_lower"]),
                control("button_option1", "Option 1"),
            ] + buttons("Pause") + [
                control("button_option2", "Option 2"),
            ]
        )),
        Entry(consoleKeys: ["ngp"], model: ControllerModelDescriptor(
            displayName: "Neo Geo Pocket",
            resourceName: "pad_ngp",
            controls: [
                stick("stick", "Stick"),
            ] + buttons("A", "B", "Option")
        )),
        Entry(consoleKeys: ["ngpc"], model: ControllerModelDescriptor(
            displayName: "Neo Geo Pocket Color",
            resourceName: "pad_ngpc",
            controls: [
                stick("stick", "Stick"),
            ] + buttons("A", "B", "Option")
        )),
        Entry(consoleKeys: ["dos"], model: ControllerModelDescriptor(
            displayName: "Gravis PC GamePad",
            resourceName: "pad_dos",
            controls: dpad + buttons("Red", "Blue", "Green", "Yellow")
        )),
    ]
}
