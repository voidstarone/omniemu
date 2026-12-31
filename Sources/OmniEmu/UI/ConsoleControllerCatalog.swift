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

    /// The controller to show for a console, or for the key of one of its
    /// other controllers or light guns; nil for an unknown key.
    static func controller(forConsoleKey key: String) -> ControllerModelDescriptor? {
        entries.first { $0.consoleKeys.contains(key) }?.model ?? ConsoleGunCatalog.gun(forKey: key)?.model
    }

    /// The PlayStation's original controller, without sticks.
    static let digitalPlayStationKey = "psx-digital"
    /// Namco's analog pad that twists in the middle to steer.
    static let neGconKey = "psx-negcon"
    static let arcadeWheelKey = "arcade-wheel"
    /// For the few driving cabinets with a clutch and four gears.
    static let arcadeClutchWheelKey = "arcade-wheel-clutch"
    static let arcadeHandlebarsKey = "arcade-handlebars"
    static let arcadeYokeKey = "arcade-yoke"
    static let arcadeFlightStickKey = "arcade-flight-stick"
    static let arcadeTwinSticksKey = "arcade-twin-sticks"
    static let arcadeDanceStageKey = "arcade-dance-stage"
    /// A knob to turn beside a joystick, whichever kind MAME says it is.
    static let arcadeSpinnerKey = "arcade-spinner"
    static let arcadeTrackballKey = "arcade-trackball"
    static let drivingForceKey = "ps2-wheel"
    static let drivingForceProKey = "ps2-wheel-pro"
    static let logitechG27Key = "ps3-wheel"

    /// The Wii Remote held like a NES pad, on its own, and with the Classic
    /// Controller plugged in; and the GameCube pad the first Wiis took.
    static let sidewaysWiiRemoteKey = "wii-sideways"
    static let wiiRemoteKey = "wii-remote"
    static let classicWiiKey = "wii-classic"
    static let gameCubeOnWiiKey = "wii-gamecube"
    /// The Genesis' later pad, with X, Y, Z and Mode.
    static let sixButtonGenesisKey = "genesis-6button"
    static let atariPaddleKey = "a2600-paddle"
    /// Looks like the paddle, but turns without end.
    static let atariDrivingKey = "a2600-driving"

    /// Consoles that came with different controllers, the usual one first.
    /// The usual one goes by the console's own key. Keys are saved in
    /// layouts: do not rename them.
    private static let choices = [
        "psx": ["psx", digitalPlayStationKey, neGconKey],
        "arcade": [
            "arcade", arcadeWheelKey, arcadeClutchWheelKey, arcadeHandlebarsKey, arcadeFlightStickKey, arcadeYokeKey,
            arcadeTwinSticksKey, arcadeSpinnerKey, arcadeTrackballKey, arcadeDanceStageKey,
        ],
        "ps2": ["ps2", drivingForceKey, drivingForceProKey],
        "ps3": ["ps3", logitechG27Key],
        "wii": ["wii", sidewaysWiiRemoteKey, wiiRemoteKey, classicWiiKey, gameCubeOnWiiKey],
        "genesis": ["genesis", sixButtonGenesisKey],
        "a2600": ["a2600", atariPaddleKey, atariDrivingKey],
    ]

    /// Keys of the controllers a console can be played with.
    static func controllerKeys(forConsoleKey key: String) -> [String] {
        choices[key] ?? [key]
    }

    /// Whether a key is a console's other controller or a light gun, not its
    /// usual controller.
    static func isAlternative(_ controllerKey: String) -> Bool {
        choices.values.contains { $0.dropFirst().contains(controllerKey) }
            || ConsoleGunCatalog.gun(forKey: controllerKey) != nil
    }

    private typealias Control = ControllerModelDescriptor.Control

    private static let topEdge = ControllerViewAngle(pitch: 50)
    /// Joysticks point straight at the viewer from the front, which hides
    /// their shape, so they rest tilted.
    private static let joystickRest = ControllerViewAngle(yaw: 25, pitch: 35)

    /// A control made of the one node it is named after.
    private static func control(_ id: String, _ label: LocalizedStringResource, _ angle: ControllerViewAngle? = nil) -> Control {
        Control(id: id, label: label, nodeNames: [id], viewAngle: angle)
    }

    private static func stick(_ id: String, _ label: LocalizedStringResource, pressable: Bool = false) -> Control {
        Control(id: id, label: label, nodeNames: [id], kind: pressable ? .pressableStick : .stick)
    }

    private static let dpad = [
        control("dpad_up", "D-pad up"), control("dpad_down", "D-pad down"),
        control("dpad_left", "D-pad left"), control("dpad_right", "D-pad right"),
    ]

    /// Buttons called what is printed on them: "A" is node `button_a`.
    private static func buttons(_ labels: LocalizedStringResource...) -> [Control] {
        labels.map { control("button_" + $0.key.lowercased(), $0) }
    }

    private static let playStationMainButtons = buttons("Cross", "Circle", "Square", "Triangle") + [
        control("shoulder_left", "L1", topEdge), control("shoulder_right", "R1", topEdge),
        control("trigger_left", "L2", topEdge), control("trigger_right", "R2", topEdge),
    ]
    private static let playStationButtons = playStationMainButtons + buttons("Select", "Start")

    private static let twinSticks = [
        stick("stick_left", "Left Stick", pressable: true), stick("stick_right", "Right Stick", pressable: true),
    ]

    /// Both Xboxes' pads are shown as the later one. The first had two more
    /// buttons on its face where that has shoulders.
    private static func xboxPad(_ displayName: LocalizedStringResource, _ shoulders: [Control]) -> ControllerModelDescriptor {
        ControllerModelDescriptor(
            displayName: displayName,
            resourceName: "pad_xbox",
            controls: dpad + [
                control("button_a", "A", node: "button_south"), control("button_b", "B", node: "button_east"),
                control("button_x", "X", node: "button_west"), control("button_y", "Y", node: "button_north"),
            ] + shoulders + [
                control("trigger_left", "LT", topEdge), control("trigger_right", "RT", topEdge),
                control("button_select", "Back"), control("button_start", "Start"),
            ] + twinSticks
        )
    }

    // MARK: Wheels
    // One model stands for every wheel: rim, buttons, pedals and shifter.

    private static func wheel(_ displayName: LocalizedStringResource, _ controls: [Control]) -> ControllerModelDescriptor {
        ControllerModelDescriptor(
            displayName: displayName,
            resourceName: "pad_wheel",
            controls: [Control(id: "steering", label: "Steering", nodeNames: ["wheel"], kind: .turn)] + controls
        )
    }

    /// A control under another name than its node's.
    private static func control(_ id: String, _ label: LocalizedStringResource, node: String, _ angle: ControllerViewAngle? = nil) -> Control {
        Control(id: id, label: label, nodeNames: [node], viewAngle: angle)
    }

    private static let gasAndBrake = [control("pedal_gas", "Gas"), control("pedal_brake", "Brake")]
    private static let clutch = [control("pedal_clutch", "Clutch")]

    private static let playStationWheelButtons = dpad + buttons("Cross", "Circle", "Square", "Triangle") + [
        control("shoulder_left", "L1 (left paddle)"), control("shoulder_right", "R1 (right paddle)"),
        control("trigger_left", "L2"), control("trigger_right", "R2"),
    ]

    private static let stickButtons = buttons("L3", "R3")

    private static let wiiRemoteButtons = dpad + buttons("A") + [
        control("button_b", "B", ControllerViewAngle(yaw: 180)),
        control("button_minus", "−"),
    ] + buttons("Home") + [
        control("button_plus", "+"),
    ] + buttons("1", "2")

    /// Something done with the whole controller, shown at the given parts.
    private static func motion(_ id: String, _ label: LocalizedStringResource, at nodes: [String], isDirectional: Bool = true) -> Control {
        Control(id: id, label: label, nodeNames: nodes, kind: isDirectional ? .stick : .button, isMotion: true)
    }

    private static let wiiPointer = [motion("pointer", "Pointer", at: ["infrared_window"])]
    private static let wiiMotions = [
        motion("tilt", "Tilt", at: ["body"]),
        motion("swing", "Swing", at: ["body"]),
        motion("shake", "Shake", at: ["body"], isDirectional: false),
    ]

    private static let leftAndRightShoulders = [
        control("shoulder_left", "L", topEdge), control("shoulder_right", "R", topEdge),
    ]

    /// A panel with what is played on its left and the usual six buttons.
    private static func arcadePanel(_ displayName: LocalizedStringResource, _ resourceName: String, _ controls: [Control]) -> ControllerModelDescriptor {
        ControllerModelDescriptor(
            displayName: displayName,
            resourceName: resourceName,
            controls: controls + arcadeButtons(6),
            restAngle: ControllerViewAngle(yaw: 20, pitch: 25)
        )
    }

    /// The numbered buttons, Start and Coin every arcade panel has.
    private static func arcadeButtons(_ count: Int) -> [Control] {
        (1...count).map { control("button_\($0)", "Button \($0)") } + buttons("Start", "Coin")
    }

    /// Atari's two controllers with a knob share one housing.
    private static func atariKnob(_ displayName: LocalizedStringResource, _ resourceName: String, _ controls: [Control]) -> ControllerModelDescriptor {
        ControllerModelDescriptor(
            displayName: displayName, resourceName: resourceName, controls: controls,
            // From the player's side, where the knob hides nothing.
            restAngle: ControllerViewAngle(yaw: 25, pitch: -30)
        )
    }

    private static func knob(_ id: String, _ label: LocalizedStringResource, node: String) -> Control {
        Control(id: id, label: label, nodeNames: [node], kind: .turn)
    }

    static let entries: [Entry] = [
        Entry(consoleKeys: ["arcade"], model: arcadePanel("Arcade Control Panel", "pad_arcade", [stick("stick", "Joystick")])),
        Entry(consoleKeys: [arcadeSpinnerKey], model: arcadePanel(
            "Arcade Spinner or Paddle", "pad_arcade_spinner",
            [knob("spinner", "Spinner", node: "spinner"), stick("stick", "Joystick")]
        )),
        Entry(consoleKeys: [arcadeTrackballKey], model: arcadePanel(
            "Arcade Trackball", "pad_arcade_trackball", [stick("trackball", "Trackball")]
        )),
        // Games use the numbered buttons for gears, views and the like, each
        // in its own way. The shifter's two ways are buttons 5 and 6, and
        // button 3 the view, as in OutRun 2.
        Entry(consoleKeys: [arcadeWheelKey], model: ControllerModelDescriptor(
            displayName: "Steering Wheel and Pedals",
            resourceName: "pad_arcade_wheel",
            controls: [Control(id: "steering", label: "Steering", nodeNames: ["wheel"], kind: .turn)] + gasAndBrake
                + arcadeButtons(10)
        )),
        Entry(consoleKeys: [arcadeHandlebarsKey], model: ControllerModelDescriptor(
            displayName: "Motorcycle Handlebars",
            resourceName: "pad_arcade_handlebars",
            controls: [
                stick("bars", "Handlebars"), control("pedal_gas", "Throttle", node: "throttle"),
                control("pedal_brake", "Brake", node: "brake_lever"),
            ] + arcadeButtons(6),
            restAngle: ControllerViewAngle(pitch: 20)
        )),
        Entry(consoleKeys: [arcadeFlightStickKey], model: ControllerModelDescriptor(
            displayName: "Flight Stick and Throttle",
            resourceName: "pad_arcade_flight_stick",
            controls: [
                stick("stick", "Flight Stick"),
                Control(id: "throttle", label: "Throttle", nodeNames: ["throttle"], kind: .lever),
            ] + arcadeButtons(6),
            restAngle: ControllerViewAngle(yaw: 20, pitch: 30)
        )),
        // Triggers 1 and 4 are on the far side of the grips.
        Entry(consoleKeys: [arcadeYokeKey], model: ControllerModelDescriptor(
            displayName: "Flight Yoke",
            resourceName: "pad_arcade_yoke",
            controls: [
                stick("yoke", "Yoke"),
                control("button_1", "Button 1", ControllerViewAngle(yaw: 180)), control("button_2", "Button 2"),
                control("button_3", "Button 3"), control("button_4", "Button 4", ControllerViewAngle(yaw: 180)),
            ] + buttons("Start", "Coin"),
            restAngle: ControllerViewAngle(yaw: 15, pitch: 25)
        )),
        Entry(consoleKeys: [arcadeTwinSticksKey], model: ControllerModelDescriptor(
            displayName: "Twin Joysticks",
            resourceName: "pad_arcade_twin_sticks",
            controls: [stick("stick_left", "Left Stick"), stick("stick_right", "Right Stick")] + arcadeButtons(4),
            restAngle: ControllerViewAngle(yaw: 20, pitch: 25)
        )),
        Entry(consoleKeys: [arcadeDanceStageKey], model: ControllerModelDescriptor(
            displayName: "Dance Stage",
            resourceName: "pad_arcade_dance_stage",
            controls: [
                control("dpad_up", "Up Arrow"), control("dpad_down", "Down Arrow"),
                control("dpad_left", "Left Arrow"), control("dpad_right", "Right Arrow"),
            ] + arcadeButtons(6),
            restAngle: ControllerViewAngle(yaw: 10, pitch: 35)
        )),
        Entry(consoleKeys: [arcadeClutchWheelKey], model: wheel("Steering Wheel with Clutch", gasAndBrake + clutch + [
            control("button_1", "Button 1", node: "button_cross"), control("button_2", "Button 2", node: "button_circle"),
            control("button_3", "Button 3", node: "button_square"), control("button_4", "Button 4", node: "button_triangle"),
            control("button_5", "Button 5", node: "shoulder_left"),
            control("button_6", "Button 6", node: "shoulder_right"),
            control("button_7", "Button 7", node: "trigger_left"), control("button_8", "Button 8", node: "trigger_right"),
            control("button_9", "Button 9", node: "button_l3"), control("button_10", "Button 10", node: "button_r3"),
            control("button_start", "Start"), control("button_coin", "Coin", node: "button_select"),
        ])),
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
        Entry(consoleKeys: [neGconKey], model: ControllerModelDescriptor(
            displayName: "neGcon",
            resourceName: "pad_negcon",
            controls: [
                Control(id: "twist", label: "Twist", nodeNames: ["grip_left", "grip_right"], kind: .turn),
            ] + dpad + buttons("A", "B", "I", "II") + leftAndRightShoulders + buttons("Start")
        )),
        Entry(consoleKeys: [drivingForceKey], model: wheel(
            "Driving Force Wheel", gasAndBrake + playStationWheelButtons + buttons("Select", "Start")
        )),
        Entry(consoleKeys: [drivingForceProKey], model: wheel(
            "Driving Force Pro Wheel", gasAndBrake + playStationWheelButtons + stickButtons + buttons("Select", "Start")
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
        // Games use the touchpad's click, never the Share button.
        Entry(consoleKeys: ["ps4"], model: ControllerModelDescriptor(
            displayName: "DualShock 4",
            resourceName: "pad_ds4",
            controls: dpad + playStationMainButtons + [
                control("button_select", "Touchpad", node: "touchpad"), control("button_start", "Options"),
            ] + buttons("PS") + twinSticks
        )),
        Entry(consoleKeys: [logitechG27Key], model: wheel(
            "Logitech G27 Wheel", gasAndBrake + clutch + playStationWheelButtons + stickButtons + [
                control("button_plus", "+"), control("button_minus", "−"),
                Control(id: "dial", label: "Dial", nodeNames: ["dial"], kind: .turn), control("button_dial", "Dial press"),
            ] + (1...6).map { control("gear_\($0)", "Gear \($0)") } + [control("gear_r", "Reverse gear")]
                + buttons("Select", "Start")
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
            regionalNames: [.japan: "Famicom Controller", .southKorea: "Comboy Controller"],
            resourceName: "pad_nes",
            controls: dpad + buttons("Select", "Start", "B", "A")
        )),
        Entry(consoleKeys: ["snes"], model: ControllerModelDescriptor(
            displayName: "Super Nintendo Controller",
            regionalNames: [.japan: "Super Famicom Controller", .southKorea: "Super Comboy Controller"],
            resourceName: "pad_snes",
            controls: dpad + buttons("B", "A", "Y", "X") + leftAndRightShoulders + buttons("Select", "Start")
        )),
        Entry(consoleKeys: ["n64"], model: ControllerModelDescriptor(
            displayName: "Nintendo 64 Controller",
            regionalNames: [.southKorea: "Comboy 64 Controller"],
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
        Entry(consoleKeys: ["gamecube", gameCubeOnWiiKey], model: ControllerModelDescriptor(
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
            controls: wiiRemoteButtons + [
                stick("stick", "Nunchuk Stick"),
                control("button_c", "C", ControllerViewAngle(yaw: 180, pitch: 35)),
                control("button_z", "Z", ControllerViewAngle(yaw: 180, pitch: 20)),
            ] + wiiPointer + wiiMotions + [
                motion("nunchuk_shake", "Shake Nunchuk", at: ["nunchuk", "nunchuk_cover"], isDirectional: false),
            ]
        )),
        // Its d-pad's directions are the player's, not the remote's.
        Entry(consoleKeys: [sidewaysWiiRemoteKey], model: ControllerModelDescriptor(
            displayName: "Wii Remote (sideways)",
            resourceName: "pad_wii_sideways",
            controls: wiiRemoteButtons + wiiMotions
        )),
        Entry(consoleKeys: [wiiRemoteKey], model: ControllerModelDescriptor(
            displayName: "Wii Remote",
            resourceName: "pad_wii_remote",
            controls: wiiRemoteButtons + wiiPointer + wiiMotions
        )),
        Entry(consoleKeys: [classicWiiKey], model: ControllerModelDescriptor(
            displayName: "Wii Classic Controller",
            resourceName: "pad_wii_classic",
            controls: dpad + buttons("A", "B", "X", "Y") + leftAndRightShoulders + [
                control("trigger_left", "ZL", topEdge),
                control("trigger_right", "ZR", topEdge),
                stick("stick_left", "Left Stick"),
                stick("stick_right", "Right Stick"),
                control("button_minus", "−"),
            ] + buttons("Home") + [
                control("button_plus", "+"),
            ]
        )),
        Entry(consoleKeys: ["wiiu"], model: ControllerModelDescriptor(
            displayName: "Wii U GamePad",
            resourceName: "pad_wiiu",
            controls: dpad + buttons("A", "B", "X", "Y") + leftAndRightShoulders + [
                control("trigger_left", "ZL", ControllerViewAngle(yaw: 180)),
                control("trigger_right", "ZR", ControllerViewAngle(yaw: 180)),
            ] + twinSticks + [
                control("button_plus", "+"),
                control("button_minus", "−"),
            ] + buttons("Home")
        )),
        Entry(consoleKeys: ["xbox"], model: xboxPad("Xbox Controller", [
            control("shoulder_left", "White button", topEdge), control("shoulder_right", "Black button", topEdge),
        ])),
        Entry(consoleKeys: ["xbox360"], model: xboxPad("Xbox 360 Controller", [
            control("shoulder_left", "LB", topEdge), control("shoulder_right", "RB", topEdge),
        ])),
        Entry(consoleKeys: ["gb"], model: ControllerModelDescriptor(
            displayName: "Game Boy",
            regionalNames: [.southKorea: "Mini Comboy"],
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
        Entry(consoleKeys: ["nds"], model: ControllerModelDescriptor(
            displayName: "Nintendo DS",
            resourceName: "pad_nds",
            controls: dpad + buttons("A", "B", "X", "Y") + leftAndRightShoulders + buttons("Select", "Start") + [
                stick("stylus", "Stylus", pressable: true),
                control("microphone", "Blow Into Microphone"),
            ]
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
            regionalNames: [.japan: "Mark III Control Pad", .southKorea: "Gam*Boy Control Pad"],
            resourceName: "pad_sms",
            controls: dpad + [
                control("button_1", "1 / Start"),
            ] + buttons("2")
        )),
        Entry(consoleKeys: ["genesis"], model: ControllerModelDescriptor(
            displayName: "Mega Drive Three-Button Pad",
            regionalNames: [
                .northAmerica: "Sega Genesis Three-Button Pad", .southKorea: "Super Gam*Boy Three-Button Pad",
            ],
            resourceName: "pad_genesis",
            controls: dpad + buttons("A", "B", "C", "Start")
        )),
        Entry(consoleKeys: ["segacd", sixButtonGenesisKey], model: ControllerModelDescriptor(
            displayName: "Mega Drive Six-Button Pad",
            regionalNames: [
                .northAmerica: "Sega Genesis Six-Button Pad", .southKorea: "Super Gam*Boy Six-Button Pad",
            ],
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
            regionalNames: [.southKorea: "Handy Gam*Boy"],
            resourceName: "pad_gamegear",
            controls: dpad + buttons("1", "2", "Start")
        )),
        Entry(consoleKeys: ["pce", "pcenginecd"], model: ControllerModelDescriptor(
            displayName: "PC Engine Pad",
            regionalNames: [.northAmerica: "TurboGrafx-16 TurboPad"],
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
        Entry(consoleKeys: [atariPaddleKey], model: atariKnob(
            "Atari 2600 Paddle (CX30)", "pad_a2600_paddle",
            [knob("paddle", "Paddle", node: "knob"), control("button_paddle", "Fire", node: "button_fire")]
        )),
        Entry(consoleKeys: [atariDrivingKey], model: atariKnob(
            "Atari 2600 Driving (CX20)", "pad_a2600_driving",
            [knob("driving", "Steering", node: "knob"), control("button_fire", "Fire")]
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
        // The arcade panel stands in: the console's joystick has the same
        // stick and its first four buttons.
        Entry(consoleKeys: ["neogeo"], model: ControllerModelDescriptor(
            displayName: "Neo Geo Joystick",
            resourceName: "pad_arcade",
            controls: [
                stick("stick", "Joystick"),
                control("button_1", "A"), control("button_2", "B"), control("button_3", "C"), control("button_4", "D"),
            ] + buttons("Start", "Coin"),
            restAngle: ControllerViewAngle(yaw: 20, pitch: 25)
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
