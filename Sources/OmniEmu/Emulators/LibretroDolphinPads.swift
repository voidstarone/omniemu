import Foundation

/// How the Dolphin core reads the RetroPad for each controller of the
/// GameCube and the Wii (DolphinLibretro/Input.cpp).
enum LibretroDolphinPads {
    typealias Targets = [String: Set<RetroPad>]

    /// Swinging is the right stick too, while this is held.
    private static let swingModifier = RetroPad.l3

    /// What a Wii game needs so that everything can be bound.
    static let wiiOptions = [
        "dolphin_swing_modifier": "L3",
        // It would turn the remote on its side with every swing.
        "dolphin_hotkey_sideways_toggle": "Disabled",
    ]
    /// Has the pointer stay where a key or the mouse left it, not jump
    /// back to the middle.
    static let steadyPointerOptions = ["dolphin_ir_mode": "0"]

    /// By console controller (`ConsoleControllerCatalog` key).
    static let targets: [String: Targets] = [
        "gamecube": gameCube,
        ConsoleControllerCatalog.gameCubeOnWiiKey: gameCube,
        // Tilting has no control left beside the Nunchuk.
        "wii": merge(dpad, stick("stick", .left), stick("pointer", .right), swing, [
            "button_a": [.a], "button_b": [.b], "button_c": [.x], "button_z": [.y],
            "button_1": [.start], "button_2": [.select], "button_minus": [.l], "button_plus": [.r],
            "button_home": [.r3], "shake": [.r2], "nunchuk_shake": [.l2],
        ]),
        ConsoleControllerCatalog.wiiRemoteKey: merge(remote, stick("pointer", .right), [
            "button_a": [.a], "button_b": [.b], "button_1": [.x], "button_2": [.y],
        ]),
        ConsoleControllerCatalog.sidewaysWiiRemoteKey: merge(remote, [
            "button_a": [.x], "button_b": [.y], "button_1": [.b], "button_2": [.a],
        ]),
        // The model calls the inner pair Z; the core has those on L and R.
        ConsoleControllerCatalog.classicWiiKey: merge(dpad, twinSticks, [
            "button_a": [.a], "button_b": [.b], "button_x": [.x], "button_y": [.y],
            "shoulder_left": [.l2], "shoulder_right": [.r2], "trigger_left": [.l], "trigger_right": [.r],
            "button_minus": [.select], "button_plus": [.start], "button_home": [.r3],
        ]),
    ]

    private enum Side { case left, right }

    private static let dpad: Targets = [
        "dpad_up": [.up], "dpad_down": [.down], "dpad_left": [.left], "dpad_right": [.right],
    ]
    private static let twinSticks = merge(stick("stick_left", .left), stick("stick_right", .right))
    private static let swing = stick("swing", .right).mapValues { $0.union([swingModifier]) }
    private static let remote = merge(dpad, stick("tilt", .left), swing, [
        "button_minus": [.select], "button_plus": [.start], "button_home": [.r3], "shake": [.r2],
    ])
    private static let gameCube = merge(dpad, twinSticks, [
        "button_a": [.a], "button_b": [.b], "button_x": [.x], "button_y": [.y], "button_z": [.r],
        "trigger_left": [.l2], "trigger_right": [.r2], "button_start": [.start],
    ])

    private static func stick(_ id: String, _ side: Side) -> Targets {
        let directions: [RetroPad] = switch side {
        case .left: [.leftStickUp, .leftStickDown, .leftStickLeft, .leftStickRight]
        case .right: [.rightStickUp, .rightStickDown, .rightStickLeft, .rightStickRight]
        }
        return Dictionary(uniqueKeysWithValues: zip(["up", "down", "left", "right"], directions).map { ("\(id).\($0)", [$1]) })
    }

    private static func merge(_ parts: Targets...) -> Targets {
        parts.reduce(into: [:]) { $0.merge($1) { _, new in new } }
    }
}
