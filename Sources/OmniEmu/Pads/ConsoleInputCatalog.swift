import Foundation

/// Something a player can do on a console's own controller: a button, or
/// one direction of a stick.
struct ConsoleInput: Equatable, Identifiable, Sendable {
    /// Saved in layouts: a model control's id, with the direction appended
    /// for sticks ("stick_left.up").
    let id: String
    let label: String
    /// The control of the console's model this belongs to.
    let controlID: String
    /// The name of the stick or dial this is one direction of.
    var stickName: String?
}

/// Device inputs per console input. An empty list means "nothing"; a
/// missing input means "same as the layer below".
typealias PadBindings = [String: [PadInput]]

/// The rebindable inputs of each console's controller and the layout every
/// pad starts with. Keys are the controllers' (`ConsoleControllerCatalog`). Button names in emulators are the adapters' business.
enum ConsoleInputCatalog {
    static func inputs(forConsoleKey key: String) -> [ConsoleInput] {
        let model = ConsoleControllerCatalog.controller(forConsoleKey: key)
        return (model?.controls ?? []).filter { !systemButtons.contains($0.id) && ownSystemButtons[key]?.contains($0.id) != true }.flatMap { control in
            control.inputs.map { ConsoleInput(id: $0.id, label: $0.label, controlID: control.id, stickName: $0.group) }
        }
    }

    /// The layout one kind of device starts with.
    static func defaultBindings(forConsoleKey key: String, kind: PadKind) -> PadBindings {
        let gamepad = defaultBindings(forConsoleKey: key)
        switch kind {
        case .gamepad(let family):
            guard !family.missing.isEmpty else { return gamepad }
            return gamepad.mapValues { $0.filter { input in input.padControl.map(family.missing.contains) != true } }
        case .joystick(let model): return JoystickProfile.profile(for: model).bindings(translating: gamepad)
        case .mouse: return MouseInput.bindings(for: gamepad.keys)
        case .keyboard: return KeyInput.bindings(translating: gamepad)
        case .gun: return ConsoleGunCatalog.gun(forKey: key)?.defaults ?? [:]
        }
    }

    static func defaultBindings(forConsoleKey key: String) -> PadBindings {
        let table = common.merging(exceptions[key] ?? [:]) { _, exception in exception }
        return inputs(forConsoleKey: key).reduce(into: [:]) { $0[$1.id] = table[$1.id] ?? [] }
    }

    /// Buttons that belong to the console rather than the game; emulators
    /// keep their own binding for them.
    private static let systemButtons: Set<String> = ["button_ps", "button_analog", "button_reset"]
    /// Those whose name is a button like any other elsewhere.
    private static let ownSystemButtons: [String: Set<String>] = [
        "psp": ["button_home"], "wiiu": ["button_home"],
    ]

    /// Inputs named alike sit in the same place on every console.
    private static let common: PadBindings = [
        "dpad_up": [.dpadUp], "dpad_down": [.dpadDown], "dpad_left": [.dpadLeft], "dpad_right": [.dpadRight],
        "button_cross": [.south], "button_circle": [.east], "button_square": [.west], "button_triangle": [.north],
        "shoulder_left": [.leftShoulder], "shoulder_right": [.rightShoulder],
        "trigger_left": [.leftTrigger], "trigger_right": [.rightTrigger],
        "button_select": [.select], "button_start": [.start],
        "stick_left.up": [.leftStickUp], "stick_left.down": [.leftStickDown],
        "stick_left.left": [.leftStickLeft], "stick_left.right": [.leftStickRight],
        "stick_left.press": [.leftStickPress],
        "stick_right.up": [.rightStickUp], "stick_right.down": [.rightStickDown],
        "stick_right.left": [.rightStickLeft], "stick_right.right": [.rightStickRight],
        "stick_right.press": [.rightStickPress],
        "steering.left": [.leftStickLeft], "steering.right": [.leftStickRight],
        "pedal_gas": [.rightTrigger], "pedal_brake": [.leftTrigger],
        "button_l3": [.leftStickPress], "button_r3": [.rightStickPress],
    ]

    /// Where most gamepads for other machines have the four letters too.
    private static let xboxLetters: PadBindings = [
        "button_a": [.south], "button_b": [.east], "button_x": [.west], "button_y": [.north],
    ]

    private static let superNintendoLetters: PadBindings = [
        "button_a": [.east], "button_b": [.south], "button_x": [.north], "button_y": [.west],
    ]

    private static let exceptions: [String: PadBindings] = [
        "gamecube": gameCube,
        ConsoleControllerCatalog.gameCubeOnWiiKey: gameCube,
        // The remote's trigger lies under the right hand's finger, the
        // Nunchuk's two buttons under the left's. Tilting and swinging have
        // no pad controls left and start out empty.
        "wii": wiiButtons.merging(leftStick("stick")) { $1 }.merging(rightStick("pointer")) { $1 }.merging([
            "button_a": [.south], "button_1": [.west], "button_2": [.north],
            "button_c": [.leftShoulder], "button_z": [.leftTrigger], "nunchuk_shake": [.rightShoulder],
        ]) { $1 },
        // Held like a NES pad: 2 is the main button and 1 left of it.
        // Tilting steers.
        ConsoleControllerCatalog.sidewaysWiiRemoteKey: wiiButtons
            .merging(leftStick("tilt")) { $1 }.merging(rightStick("swing")) { $1 }
            .merging(["button_2": [.south], "button_1": [.west], "button_a": [.north]]) { $1 },
        ConsoleControllerCatalog.wiiRemoteKey: wiiButtons
            .merging(leftStick("swing")) { $1 }.merging(rightStick("pointer")) { $1 }
            .merging(["button_a": [.south], "button_1": [.west], "button_2": [.north]]) { $1 },
        ConsoleControllerCatalog.classicWiiKey: [
            "button_a": [.east], "button_b": [.south], "button_x": [.north], "button_y": [.west],
            "button_minus": [.select], "button_plus": [.start], "button_home": [.rightStickPress],
        ],
        // MAME's own button order for a gamepad.
        "arcade": arcadeButtons.merging(joystick) { $1 },
        // The triggers are pedals, so what they usually do moves to the
        // right stick on every wheel. A gamepad has no controls left for
        // the rest (clutch, gears, dial): they start out empty.
        ConsoleControllerCatalog.arcadeWheelKey: drivingButtons,
        ConsoleControllerCatalog.arcadeClutchWheelKey: drivingButtons,
        ConsoleControllerCatalog.arcadeHandlebarsKey: arcadeButtons.merging(leftStick("bars")) { $1 },
        ConsoleControllerCatalog.arcadeFlightStickKey: arcadeButtons.merging(leftStick("stick")) { $1 }.merging([
            "throttle.up": [.rightStickUp], "throttle.down": [.rightStickDown],
        ]) { $1 },
        ConsoleControllerCatalog.arcadeYokeKey: arcadeButtons.merging(leftStick("yoke")) { $1 },
        // Both thumbs are on the sticks, which leaves the fingers.
        ConsoleControllerCatalog.arcadeTwinSticksKey: [
            "button_1": [.rightShoulder], "button_2": [.leftShoulder],
            "button_3": [.rightTrigger], "button_4": [.leftTrigger], "button_coin": [.select],
        ],
        ConsoleControllerCatalog.arcadeDanceStageKey: arcadeButtons,
        // The left stick works what the panel is there for, so the
        // joystick beside the spinner goes to the d-pad.
        ConsoleControllerCatalog.arcadeSpinnerKey: arcadeButtons.merging(leftStick("spinner")) { $1 }.merging([
            "stick.up": [.dpadUp], "stick.down": [.dpadDown], "stick.left": [.dpadLeft], "stick.right": [.dpadRight],
        ]) { $1 },
        ConsoleControllerCatalog.arcadeTrackballKey: arcadeButtons.merging(leftStick("trackball")) { $1 },
        ConsoleControllerCatalog.drivingForceKey: wheelTriggers,
        ConsoleControllerCatalog.drivingForceProKey: wheelTriggers,
        // RPCS3 cannot take a stick pushed right or down for a button.
        ConsoleControllerCatalog.logitechG27Key: [
            "trigger_left": [.rightStickLeft], "trigger_right": [.rightStickUp],
        ],
        // A and B are where DuckStation has them. I and II are analog and
        // stand for Cross and Square, so those buttons work them too.
        ConsoleControllerCatalog.neGconKey: [
            "twist.left": [.leftStickLeft], "twist.right": [.leftStickRight],
            "button_a": [.east], "button_b": [.north],
            "button_i": [.rightTrigger, .south], "button_ii": [.leftTrigger, .west],
        ],
        "nes": twoButtons, "gb": twoButtons, "gbc": twoButtons, "gba": twoButtons,
        // Named after letters, but laid out like the pad.
        "snes": superNintendoLetters,
        "nds": superNintendoLetters.merging(rightStick("stylus")) { $1 }.merging([
            "stylus.press": [.rightTrigger, .rightStickPress], "microphone": [.leftStickPress],
        ]) { $1 },
        "n64": [
            "stick.up": [.leftStickUp], "stick.down": [.leftStickDown],
            "stick.left": [.leftStickLeft], "stick.right": [.leftStickRight],
            "button_a": [.south], "button_b": [.west], "button_z": [.leftTrigger],
            "button_c_up": [.rightStickUp], "button_c_down": [.rightStickDown],
            "button_c_left": [.rightStickLeft], "button_c_right": [.rightStickRight],
        ],
        "wiiu": wiiUButtons,
        "psp": leftStick("stick"),
        "sg1000": joystick.merging(["button_1": [.south], "button_2": [.east]]) { $1 },
        "sms": ["button_1": [.south], "button_2": [.east]],
        "gamegear": ["button_1": [.south], "button_2": [.east]],
        "genesis": sixButtons, ConsoleControllerCatalog.sixButtonGenesisKey: sixButtons, "segacd": sixButtons,
        "saturn": [
            "button_a": [.south], "button_b": [.east], "button_c": [.rightShoulder],
            "button_x": [.west], "button_y": [.north], "button_z": [.leftShoulder],
            "shoulder_left": [.leftTrigger], "shoulder_right": [.rightTrigger],
        ],
        "dreamcast": leftStick("stick").merging(xboxLetters) { $1 },
        "xbox": xboxLetters, "xbox360": xboxLetters,
        "pce": turboPad, "pcenginecd": turboPad,
        "a2600": joystick.merging(["button_fire": [.south]]) { $1 },
        ConsoleControllerCatalog.atariPaddleKey: leftStick("paddle").merging(["button_paddle": [.south]]) { $1 },
        ConsoleControllerCatalog.atariDrivingKey: leftStick("driving").merging(["button_fire": [.south]]) { $1 },
        "a7800": joystick.merging(["button_left": [.south], "button_right": [.east]]) { $1 },
        // Too few buttons for all: the right pair of fire buttons, which
        // does what the left one does, starts without.
        "a5200": joystick.merging([
            "button_fire_lower_left": [.south], "button_fire_upper_left": [.east],
            "button_star": [.west], "button_hash": [.north],
            "button_0": [.rightShoulder], "button_1": [.rightTrigger], "button_3": [.leftTrigger],
            "button_5": [.rightStickPress], "button_7": [.leftStickPress], "button_9": [.leftShoulder],
            "button_2": [.rightStickUp], "button_8": [.rightStickDown],
            "button_4": [.rightStickLeft], "button_6": [.rightStickRight],
            "button_pause": [.select],
        ]) { $1 },
        "lynx": [
            "button_a": [.east], "button_b": [.south], "button_option1": [.leftShoulder],
            "button_option2": [.rightShoulder], "button_pause": [.start],
        ],
        // The Gravis PC GamePad's four, by place.
        "dos": ["button_red": [.west], "button_blue": [.north], "button_green": [.east], "button_yellow": [.south]],
        "neogeo": arcadeButtons.merging(joystick) { $1 },
        "ngp": neoGeoPocket, "ngpc": neoGeoPocket,
    ]

    private static let arcadeButtons: PadBindings = [
        "button_1": [.south], "button_2": [.east], "button_3": [.west], "button_4": [.north],
        "button_5": [.leftShoulder], "button_6": [.rightShoulder],
        "button_coin": [.select],
    ]

    private static let drivingButtons = arcadeButtons.merging([
        "button_7": [.rightStickLeft], "button_8": [.rightStickRight],
        "button_9": [.leftStickPress], "button_10": [.rightStickPress],
    ]) { $1 }

    private static let wheelTriggers: PadBindings = [
        "trigger_left": [.rightStickLeft], "trigger_right": [.rightStickRight],
    ]

    /// By place: B is left below the big A, X right of it and Y above.
    private static let gameCube: PadBindings = [
        "button_a": [.south], "button_b": [.west], "button_x": [.east], "button_y": [.north],
        "button_z": [.rightShoulder],
    ]

    /// What is the same however the Wii Remote is held.
    private static let wiiButtons: PadBindings = [
        "button_b": [.rightTrigger], "button_minus": [.select], "button_plus": [.start],
        "button_home": [.rightStickPress], "shake": [.east],
    ]

    private static func leftStick(_ id: String) -> PadBindings {
        ["\(id).up": [.leftStickUp], "\(id).down": [.leftStickDown],
         "\(id).left": [.leftStickLeft], "\(id).right": [.leftStickRight]]
    }

    private static func rightStick(_ id: String) -> PadBindings {
        ["\(id).up": [.rightStickUp], "\(id).down": [.rightStickDown],
         "\(id).left": [.rightStickLeft], "\(id).right": [.rightStickRight]]
    }

    /// Nintendo's A is the button on the right.
    private static let twoButtons: PadBindings = ["button_a": [.east], "button_b": [.south]]
    private static let wiiUButtons: PadBindings = [
        "button_a": [.east], "button_b": [.south], "button_x": [.north], "button_y": [.west],
        "button_minus": [.select], "button_plus": [.start],
    ]
    private static let joystick: PadBindings = [
        "stick.up": [.leftStickUp, .dpadUp], "stick.down": [.leftStickDown, .dpadDown],
        "stick.left": [.leftStickLeft, .dpadLeft], "stick.right": [.leftStickRight, .dpadRight],
    ]
    private static let sixButtons: PadBindings = [
        "button_a": [.west], "button_b": [.south], "button_c": [.east],
        "button_x": [.leftShoulder], "button_y": [.north], "button_z": [.rightShoulder], "button_mode": [.select],
    ]
    private static let turboPad: PadBindings = [
        "button_i": [.east], "button_ii": [.south], "button_turbo_i": [.north], "button_turbo_ii": [.west],
        "button_run": [.start],
    ]
    private static let neoGeoPocket = joystick.merging([
        "button_a": [.south], "button_b": [.east], "button_option": [.start],
    ]) { $1 }
}
