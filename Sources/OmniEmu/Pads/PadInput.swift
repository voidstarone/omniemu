import Foundation

/// Something on a player's own device that can work a console input: a
/// control of a gamepad, whose layout is known, or a numbered input of a
/// device without one (a wheel, a joystick), or a movement or button of the
/// mouse. A kind of device that reports differently gets a case of its own.
///
/// Saved in layouts as one string: a gamepad control's own name, as before
/// other devices existed, or the numbered input's ("axis0-", "button5") or
/// the mouse's ("mouseX-") or the key's ("key12").
enum PadInput: Hashable, Sendable {
    case control(PadControl)
    case joystick(JoystickInput)
    case mouse(MouseInput)
    case key(KeyInput)
}

extension PadInput: RawRepresentable, Codable {
    init?(rawValue: String) {
        if let control = PadControl(rawValue: rawValue) {
            self = .control(control)
        } else if let joystick = JoystickInput(rawValue: rawValue) {
            self = .joystick(joystick)
        } else if let mouse = MouseInput(rawValue: rawValue) {
            self = .mouse(mouse)
        } else if let key = KeyInput(rawValue: rawValue) {
            self = .key(key)
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .control(let control): return control.rawValue
        case .joystick(let joystick): return joystick.rawValue
        case .mouse(let mouse): return mouse.rawValue
        case .key(let key): return key.rawValue
        }
    }
}

/// Gamepad controls by their own names, for tables of layouts.
extension PadInput {
    static let south = control(.south), east = control(.east), west = control(.west), north = control(.north)
    static let leftShoulder = control(.leftShoulder), rightShoulder = control(.rightShoulder)
    static let leftTrigger = control(.leftTrigger), rightTrigger = control(.rightTrigger)
    static let leftStickPress = control(.leftStickPress), rightStickPress = control(.rightStickPress)
    static let select = control(.select), start = control(.start)
    static let dpadUp = control(.dpadUp), dpadDown = control(.dpadDown)
    static let dpadLeft = control(.dpadLeft), dpadRight = control(.dpadRight)
    static let leftStickUp = control(.leftStickUp), leftStickDown = control(.leftStickDown)
    static let leftStickLeft = control(.leftStickLeft), leftStickRight = control(.leftStickRight)
    static let rightStickUp = control(.rightStickUp), rightStickDown = control(.rightStickDown)
    static let rightStickLeft = control(.rightStickLeft), rightStickRight = control(.rightStickRight)
}

extension PadInput {
    /// The gamepad control this is; nil for other devices' inputs.
    var padControl: PadControl? {
        if case .control(let control) = self { return control }
        return nil
    }

    /// Whether both take the same movement: equal inputs, or a whole axis
    /// and a half of it. One movement works one console input.
    func overlaps(_ other: PadInput) -> Bool {
        if case .joystick(.axis(let axis, let span)) = self, case .joystick(.axis(let otherAxis, let otherSpan)) = other {
            return axis == otherAxis && (span == otherSpan || span.isWhole || otherSpan.isWhole)
        }
        return self == other
    }

    /// The input for another direction of the same d-pad or hat; nil for
    /// anything else.
    func crossInput(_ direction: ControlDirection) -> PadInput? {
        switch self {
        case .control(let control):
            return control.push?.part == .dpad ? .control(PadControl.DirectionalPart.dpad.control(direction)) : nil
        case .joystick(.hat(let hat, _)):
            return .joystick(.hat(hat, direction))
        case .joystick, .mouse, .key:
            return nil
        }
    }

    /// The mouse moving, not a button of it.
    var isMouseMotion: Bool {
        if case .mouse(.motion) = self { true } else { false }
    }

    /// The other way round on the same stick or half axis; nil for
    /// anything that goes only one way.
    var opposite: PadInput? {
        switch self {
        case .control(let control):
            return control.push.map { .control($0.part.control($0.direction.opposite)) }
        case .joystick(.hat(let hat, let direction)):
            return .joystick(.hat(hat, direction.opposite))
        case .joystick(.axis(let axis, .negativeHalf)):
            return .joystick(.axis(axis, .positiveHalf))
        case .joystick(.axis(let axis, .positiveHalf)):
            return .joystick(.axis(axis, .negativeHalf))
        case .joystick, .key:
            return nil
        case .mouse(let mouse):
            return mouse.opposite.map(PadInput.mouse)
        }
    }
}

/// An input of a joystick device by its SDL number, counted from 0.
enum JoystickInput: Hashable, Sendable {
    case button(Int)
    case hat(Int, ControlDirection)
    case axis(Int, AxisSpan)

    /// The part of an axis an input takes, and which way it grows.
    enum AxisSpan: String, CaseIterable, Sendable {
        /// From the centre: a wheel turned left, a stick pushed right.
        case negativeHalf = "-", positiveHalf = "+"
        /// From end to end: a pedal that rests at the lowest value, or
        /// (inverted) at the highest.
        case full = "", fullInverted = "~"

        var isWhole: Bool { self == .full || self == .fullInverted }
    }
}

/// Raw values are saved in layouts: do not change how they are written.
extension JoystickInput: RawRepresentable, Codable {
    init?(rawValue: String) {
        let kind = rawValue.prefix(while: \.isLetter)
        let digits = rawValue.dropFirst(kind.count).prefix(while: \.isNumber)
        let rest = String(rawValue.dropFirst(kind.count + digits.count))
        guard let number = Int(digits) else { return nil }
        switch kind {
        case "button" where rest.isEmpty:
            self = .button(number)
        case "hat":
            guard let direction = ControlDirection(rawValue: rest) else { return nil }
            self = .hat(number, direction)
        case "axis":
            guard let span = AxisSpan(rawValue: rest) else { return nil }
            self = .axis(number, span)
        default:
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .button(let number): return "button\(number)"
        case .hat(let number, let direction): return "hat\(number)\(direction.rawValue)"
        case .axis(let number, let span): return "axis\(number)\(span.rawValue)"
        }
    }
}

extension JoystickInput {
    /// What to call it on a device whose own names are not known.
    var label: String {
        switch self {
        case .button(let number): return String(localized: "Button \(number + 1)")
        case .hat(let number, let direction): return direction.label(of: String(localized: "Hat \(number + 1)"))
        case .axis(let number, .negativeHalf): return String(localized: "Axis \(number + 1) −")
        case .axis(let number, .positiveHalf): return String(localized: "Axis \(number + 1) +")
        case .axis(let number, .full), .axis(let number, .fullInverted): return String(localized: "Axis \(number + 1)")
        }
    }
}
