import PlayerControl

/// What one player holds down and how far.
public struct PlayerInput: Equatable, Sendable {
    public var buttons: JoypadState
    public var analog: AnalogState

    public init(buttons: JoypadState = JoypadState(), analog: AnalogState = AnalogState()) {
        self.buttons = buttons
        self.analog = analog
    }

    /// Both devices at once; the stick pushed further counts.
    public func union(_ other: PlayerInput) -> PlayerInput {
        var analog = analog
        analog.left = Self.further(analog.left, other.analog.left)
        analog.right = Self.further(analog.right, other.analog.right)
        analog.leftTrigger = max(analog.leftTrigger, other.analog.leftTrigger)
        analog.rightTrigger = max(analog.rightTrigger, other.analog.rightTrigger)
        return PlayerInput(buttons: buttons.union(other.buttons), analog: analog)
    }

    private static func further(_ one: SIMD2<Float>, _ other: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(abs(other.x) > abs(one.x) ? other.x : one.x, abs(other.y) > abs(one.y) ? other.y : one.y)
    }
}

/// A gamepad or keyboard read by the numbers a layout uses.
public protocol InputSourceReading {
    func isHeld(_ source: Int) -> Bool
    /// From 0 to 1.
    func value(of source: Int) -> Float
}

/// As a gamepad whose own controls work others.
extension PlayerInput: InputSourceReading {
    /// How far a stick goes before it counts as a button.
    private static let stickThreshold: Float = 0.5

    public func isHeld(_ source: Int) -> Bool {
        JoypadButton(rawValue: source).map { buttons[$0] }
            ?? (PlayerInputLayout.controls.contains(source) && value(of: source) > Self.stickThreshold)
    }

    public func value(of source: Int) -> Float {
        switch source {
        case JoypadButton.l2.rawValue: max(analog.leftTrigger, 0)
        case JoypadButton.r2.rawValue: max(analog.rightTrigger, 0)
        case 16: max(analog.left.x, 0)
        case 17: max(-analog.left.x, 0)
        case 18: max(-analog.left.y, 0)
        case 19: max(analog.left.y, 0)
        case 20: max(analog.right.x, 0)
        case 21: max(-analog.right.x, 0)
        case 22: max(-analog.right.y, 0)
        case 23: max(analog.right.y, 0)
        default: isHeld(source) ? 1 : 0
        }
    }
}

extension PlayerInput {
    /// As a layout has it, nil leaving everything as it is.
    /// - Parameter sticksAreDpad: lets the left stick stand in for the d-pad,
    ///   unless the layout uses it for something else.
    public func arranged(by layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput {
        var input = layout?.input(from: self) ?? self
        guard sticksAreDpad, layout?.usesLeftStickAsSource != true else { return input }
        let stick = analog.left
        if stick.y > Self.stickThreshold { input.buttons[.up] = true }
        if stick.y < -Self.stickThreshold { input.buttons[.down] = true }
        if stick.x < -Self.stickThreshold { input.buttons[.left] = true }
        if stick.x > Self.stickThreshold { input.buttons[.right] = true }
        return input
    }
}

extension PlayerInputLayout {
    private static let leftStick = 16, rightStick = 20

    public func input(from device: some InputSourceReading) -> PlayerInput {
        func value(_ control: Int) -> Float { (sources[control] ?? []).map(device.value).max() ?? 0 }
        /// Right, left, down and up follow each other.
        func stick(_ first: Int) -> SIMD2<Float> {
            SIMD2(value(first) - value(first + 1), value(first + 3) - value(first + 2))
        }
        var input = PlayerInput()
        for button in JoypadButton.allCases {
            input.buttons[button] = sources[button.rawValue]?.contains(where: device.isHeld) == true
        }
        input.analog.left = stick(Self.leftStick)
        input.analog.right = stick(Self.rightStick)
        for stick in AnalogStick.allCases where isPushedByMouse(stick) { input.analog.skipDeadZone(of: stick) }
        input.analog.leftTrigger = value(JoypadButton.l2.rawValue)
        input.analog.rightTrigger = value(JoypadButton.r2.rawValue)
        return input
    }

    private func isPushedByMouse(_ stick: AnalogStick) -> Bool {
        let first = stick == .left ? Self.leftStick : Self.rightStick
        return (first ..< first + 4).contains { sources[$0]?.contains { MouseSource(number: $0)?.isMotion == true } == true }
    }

    /// Whether the left stick of the device does something of its own.
    public var usesLeftStickAsSource: Bool {
        sources.values.contains { !$0.isDisjoint(with: Self.leftStick ..< Self.rightStick) }
    }
}

/// Whose pad is whose. The kind is all macOS tells about a pad.
public enum PadSeating {
    /// The player of each pad, both counted from 0. Players who chose a kind
    /// of pad get the first of it; the other pads fill the seats left over.
    /// Nobody in `taken` gets one.
    public static func players(ofPads kinds: [String], choices: [Int: String], taken: Set<Int> = []) -> [Int] {
        var players = [Int?](repeating: nil, count: kinds.count)
        for (player, kind) in choices.sorted(by: { $0.key < $1.key }) {
            if let pad = kinds.indices.first(where: { players[$0] == nil && kinds[$0] == kind }) { players[pad] = player }
        }
        var taken = taken.union(players.compactMap { $0 })
        return players.map { player in
            if let player { return player }
            let free = (0...).first { !taken.contains($0) } ?? kinds.count
            taken.insert(free)
            return free
        }
    }
}
