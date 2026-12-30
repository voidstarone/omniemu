import Foundation

/// How MAME's core reads the RetroPad for each arcade controller but the
/// usual joystick (input_retro.cpp and assignmenthelper.cpp in
/// mame-libretro). What is missing here has no control left in the core: a
/// clutch, and buttons past the eighth.
enum LibretroArcadePads {
    typealias Targets = [String: Set<RetroPad>]

    /// By console controller (`ConsoleControllerCatalog` key).
    static let targets: [String: Targets] = [
        ConsoleControllerCatalog.arcadeWheelKey: driving,
        ConsoleControllerCatalog.arcadeClutchWheelKey: driving,
        ConsoleControllerCatalog.arcadeHandlebarsKey: merge(leftStick("bars"), pedals, buttons(6)),
        ConsoleControllerCatalog.arcadeFlightStickKey: merge(leftStick("stick"), buttons(6), [
            "throttle.up": [.rightStickUp, .r2], "throttle.down": [.rightStickDown],
        ]),
        ConsoleControllerCatalog.arcadeYokeKey: merge(leftStick("yoke"), buttons(4)),
        ConsoleControllerCatalog.arcadeTwinSticksKey: merge(leftStick("stick_left"), buttons(4), [
            "stick_right.up": [.rightStickUp], "stick_right.down": [.rightStickDown],
            "stick_right.left": [.rightStickLeft], "stick_right.right": [.rightStickRight],
        ]),
        ConsoleControllerCatalog.arcadeSpinnerKey: merge(leftStick("spinner"), buttons(6), [
            "stick.up": [.up], "stick.down": [.down], "stick.left": [.left], "stick.right": [.right],
        ]).filter { !["spinner.up", "spinner.down"].contains($0.key) },
        ConsoleControllerCatalog.arcadeTrackballKey: merge(leftStick("trackball"), buttons(6)),
        ConsoleControllerCatalog.arcadeDanceStageKey: merge(buttons(6), [
            "dpad_up": [.up], "dpad_down": [.down], "dpad_left": [.left], "dpad_right": [.right],
        ]),
    ]

    /// Controls that are the operator's switches in a core made for a few
    /// games, by the core's name. OutRun 2's has Service and Test there.
    static let operatorControls: [String: Set<RetroPad>] = [LibretroCoreID.xemuChihiro.name: [.l3, .r3]]

    private static let pedals: Targets = ["pedal_gas": [.r2], "pedal_brake": [.l2]]
    private static let driving = merge(
        ["steering.left": [.leftStickLeft], "steering.right": [.leftStickRight]], pedals, buttons(8)
    )

    private static func buttons(_ count: Int) -> Targets {
        let order: [RetroPad] = [.b, .a, .y, .x, .l, .r, .l3, .r3]
        return order.prefix(count).enumerated().reduce(into: ["button_start": [.start], "button_coin": [.select]]) {
            $0["button_\($1.offset + 1)"] = [$1.element]
        }
    }

    private static func leftStick(_ id: String) -> Targets {
        ["\(id).up": [.leftStickUp], "\(id).down": [.leftStickDown],
         "\(id).left": [.leftStickLeft], "\(id).right": [.leftStickRight]]
    }

    private static func merge(_ parts: Targets...) -> Targets {
        parts.reduce(into: [:]) { $0.merge($1) { _, new in new } }
    }
}
