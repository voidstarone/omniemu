import Foundation

/// Something a player can do on a console's own controller: a button, or
/// one direction of a stick.
struct ConsoleInput: Equatable, Identifiable, Sendable {
    /// Saved in layouts: a model control's id, with the direction appended
    /// for sticks ("stick_left.up").
    let id: String
    let label: String
    /// The control of the console's model this belongs to; nil for inputs
    /// a later controller of the same console added.
    let controlID: String?
}

/// Pad controls per console input. An empty list means "nothing"; a
/// missing input means "same as the layer below".
typealias PadBindings = [String: [PadControl]]

/// The rebindable inputs of each console and the layout every pad starts
/// with. Button names in emulators are the adapters' business.
enum ConsoleInputCatalog {
    static func inputs(forConsoleKey key: String) -> [ConsoleInput] {
        let model = ConsoleControllerCatalog.controller(forConsoleKey: key)
        let onModel = (model?.controls ?? []).filter { !systemButtons.contains($0.id) }.flatMap { control in
            control.inputs.map { ConsoleInput(id: $0.id, label: $0.label, controlID: control.id) }
        }
        return onModel + (additions[key] ?? [])
    }

    static func defaultBindings(forConsoleKey key: String) -> PadBindings {
        let table = common.merging(exceptions[key] ?? [:]) { _, exception in exception }
        return inputs(forConsoleKey: key).reduce(into: [:]) { $0[$1.id] = table[$1.id] ?? [] }
    }

    /// Buttons that belong to the console rather than the game; emulators
    /// keep their own binding for them.
    private static let systemButtons: Set<String> = ["button_ps", "button_analog"]

    /// The PlayStation shipped without sticks; the DualShock added them.
    private static let additions: [String: [ConsoleInput]] = [
        "psx": [("stick_left", "Left Stick"), ("stick_right", "Right Stick")].flatMap { id, label in
            ControllerModelDescriptor.Control(id: id, label: label, nodeNames: [], kind: .pressableStick)
                .inputs.map { ConsoleInput(id: $0.id, label: "DualShock \($0.label)", controlID: nil) }
        },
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
    ]

    private static let exceptions: [String: PadBindings] = [
        // MAME's own button order for a gamepad.
        "arcade": [
            "stick.up": [.leftStickUp, .dpadUp], "stick.down": [.leftStickDown, .dpadDown],
            "stick.left": [.leftStickLeft, .dpadLeft], "stick.right": [.leftStickRight, .dpadRight],
            "button_1": [.south], "button_2": [.east], "button_3": [.west], "button_4": [.north],
            "button_5": [.leftShoulder], "button_6": [.rightShoulder],
            "button_coin": [.select],
        ],
    ]
}
