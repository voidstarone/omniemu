import Foundation

/// A make and model of device.
struct JoystickModel: Hashable, Sendable {
    let vendorID: Int
    let productID: Int
}

/// What a layout is remembered for and presses are told apart by: a family
/// of gamepads, which share one layout, or one model of wheel or joystick,
/// as each numbers its inputs its own way, or the mouse.
enum PadKind: Hashable, Sendable {
    case gamepad(PadFamily)
    case joystick(JoystickModel)
    case mouse
    case keyboard
    /// The light gun in one slot. Guns are all alike, and slot N is always
    /// player N's, so layouts need not tell them apart.
    case gun(slot: Int)

    /// What layouts are saved under: do not change.
    var layoutKey: String {
        switch self {
        case .gamepad(let family): return family.rawValue
        case .joystick(let model): return String(format: "joystick:%04x:%04x", model.vendorID, model.productID)
        case .mouse: return "mouse"
        case .keyboard: return "keyboard"
        case .gun: return "gun"
        }
    }

    /// Keys go by `KeyNaming`: what is printed on them is not the same everywhere.
    func label(for input: PadInput) -> String {
        switch (self, input) {
        case (.gamepad(let family), .control(let control)):
            return family.label(for: control)
        case (.joystick(let model), .joystick(let joystick)):
            return JoystickProfile.profile(for: model).names[joystick] ?? joystick.label
        case (.gun, .control(let control)):
            return GunPadButton(control)?.label ?? control.rawValue
        case (_, .control(let control)):
            return control.rawValue
        case (_, .joystick(let joystick)):
            return joystick.label
        case (.keyboard, .mouse(let mouse)):
            return mouse.labelBesideKeys
        case (_, .mouse(let mouse)):
            return mouse.label
        case (_, .key(let key)):
            return key.rawValue
        }
    }
}

extension PadReference {
    var isJoystick: Bool { joystickOnly == true }
    var isMouse: Bool { mouseOnly == true }
    var isKeyboard: Bool { keyboardOnly == true }
    /// Has a gamepad's layout, so it does for every console controller.
    var isGamepad: Bool { !isJoystick && !isMouse && !isKeyboard }

    var kind: PadKind {
        if isMouse { return .mouse }
        if isKeyboard { return .keyboard }
        return isJoystick ? .joystick(JoystickModel(vendorID: vendorID, productID: productID)) : .gamepad(family)
    }
}

extension PadLayoutStore {
    /// The kinds of gamepad by family, for callers that know no others.
    func bindings(for scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        bindings(for: scope, player: player, kind: .gamepad(family))
    }

    func inherited(by scope: PadLayoutScope, player: Int, family: PadFamily) -> PadBindings {
        inherited(by: scope, player: player, kind: .gamepad(family))
    }

    func setBindings(_ bindings: PadBindings, for scope: PadLayoutScope, player: Int, family: PadFamily) {
        setBindings(bindings, for: scope, player: player, kind: .gamepad(family))
    }
}
