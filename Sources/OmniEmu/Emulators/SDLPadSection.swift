import Foundation

/// Builds a `[PadN]` settings section in the style DuckStation and PCSX2
/// share: `Cross = SDL-0/FaceSouth`, one line per binding, a key repeated
/// for each extra binding.
struct SDLPadSection: Sendable {
    /// Emulator key per `ConsoleInput` id.
    let inputNames: [String: String]
    /// Names of the four face buttons: south, east, west, north.
    let faceNames: [String]
    /// Controller types whose bindings are these keys; the first is used
    /// when the user's port holds something else, or nothing.
    let padTypes: [String]
    /// What the emulator puts before the numbers of a joystick's axes and
    /// buttons ("+Axis0" or "+JoyAxis0"); hats have none.
    var joystickPrefix = ""
    /// Whether the controller rumbles.
    var hasMotors = true

    /// The keys PlayStation pads have in both emulators.
    static let dualShockInputNames: [String: String] = [
        "dpad_up": "Up", "dpad_down": "Down", "dpad_left": "Left", "dpad_right": "Right",
        "button_cross": "Cross", "button_circle": "Circle", "button_square": "Square", "button_triangle": "Triangle",
        "shoulder_left": "L1", "shoulder_right": "R1", "trigger_left": "L2", "trigger_right": "R2",
        "button_select": "Select", "button_start": "Start",
        "stick_left.up": "LUp", "stick_left.down": "LDown", "stick_left.left": "LLeft", "stick_left.right": "LRight",
        "stick_left.press": "L3",
        "stick_right.up": "RUp", "stick_right.down": "RDown", "stick_right.left": "RLeft", "stick_right.right": "RRight",
        "stick_right.press": "R3",
    ]

    /// The section body for a player's pad.
    /// - Parameters:
    ///   - device: the pad as the emulator names it, such as "SDL-0".
    ///   - base: the user's own section. Its settings (dead zones, scales)
    ///     and keyboard bindings stay; what it binds to a pad beyond the
    ///     console's buttons (rumble, an analog toggle) moves to this pad.
    func body(for player: PlayerPad, device: String, base: [String]) -> [String] {
        // The user's port may hold another controller than this one.
        let keys = Set(inputNames.values).union(Self.dualShockInputNames.values)
        var lines: [String] = []
        var present: Set<String> = []
        for line in base {
            guard let (key, value) = Self.split(line) else { continue }
            let isPadBinding = value.hasPrefix("SDL-")
            if key == "Type" || (isPadBinding && keys.contains(key)) { continue }
            present.insert(key)
            lines.append(isPadBinding ? "\(key) = \(Self.retargeting(value, to: device))" : line)
        }
        for motor in hasMotors && player.pad.isGamepad ? ["LargeMotor", "SmallMotor"] : [] where !present.contains(motor) {
            lines.append("\(motor) = \(device)/\(motor)")
        }
        let type = base.lazy.compactMap(Self.split).first { $0.key == "Type" }?.value
        return ["Type = \(type.flatMap { padTypes.contains($0) ? $0 : nil } ?? padTypes[0])"] + lines
            + bindings(for: player, device: device)
    }

    /// One line per input that works something.
    func bindings(for player: PlayerPad, device: String) -> [String] {
        inputNames.sorted { $0.key < $1.key }.flatMap { input, key in
            player.inputs(for: input).compactMap(name).map { "\(key) = \(device)/\($0)" }
        }
    }

    /// Nil for what no SDL device has.
    private func name(of input: PadInput) -> String? {
        switch input {
        case .control(let control): return name(of: control)
        case .joystick(.button(let number)): return "\(joystickPrefix)Button\(number)"
        case .joystick(.hat(let number, let direction)):
            let compass: [ControlDirection: String] = [.up: "North", .down: "South", .left: "West", .right: "East"]
            return "Hat\(number)\(compass[direction] ?? "")"
        case .joystick(.axis(let number, let span)):
            let axis = "\(joystickPrefix)Axis\(number)"
            return span.isWhole ? "Full\(axis)\(span.rawValue)" : "\(span.rawValue)\(axis)"
        case .mouse, .key: return nil
        }
    }

    private func name(of control: PadControl) -> String {
        switch control {
        case .south: return faceNames[0]
        case .east: return faceNames[1]
        case .west: return faceNames[2]
        case .north: return faceNames[3]
        case .leftShoulder: return "LeftShoulder"
        case .rightShoulder: return "RightShoulder"
        case .leftTrigger: return "+LeftTrigger"
        case .rightTrigger: return "+RightTrigger"
        case .leftStickPress: return "LeftStick"
        case .rightStickPress: return "RightStick"
        case .select: return "Back"
        case .start: return "Start"
        case .dpadUp: return "DPadUp"
        case .dpadDown: return "DPadDown"
        case .dpadLeft: return "DPadLeft"
        case .dpadRight: return "DPadRight"
        case .leftStickUp: return "-LeftY"
        case .leftStickDown: return "+LeftY"
        case .leftStickLeft: return "-LeftX"
        case .leftStickRight: return "+LeftX"
        case .rightStickUp: return "-RightY"
        case .rightStickDown: return "+RightY"
        case .rightStickLeft: return "-RightX"
        case .rightStickRight: return "+RightX"
        }
    }

    private static func split(_ line: String) -> (key: String, value: String)? {
        guard let equals = line.firstIndex(of: "=") else { return nil }
        return (
            line[..<equals].trimmingCharacters(in: .whitespaces),
            line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func retargeting(_ value: String, to device: String) -> String {
        value.replacingOccurrences(of: "SDL-[^/]+/", with: "\(device)/", options: .regularExpression)
    }
}
