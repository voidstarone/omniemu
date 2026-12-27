import CLibretro

/// One player's sticks and triggers. Sticks go from -1 to 1, right and up
/// being positive; triggers from 0 to 1.
public struct AnalogState: Equatable, Sendable {
    public var left = SIMD2<Float>()
    public var right = SIMD2<Float>()
    public var leftTrigger: Float = 0
    public var rightTrigger: Float = 0

    public init() {}

    /// Moves the left stick with the d-pad of `keyboard`, which has no stick.
    public mutating func push(with keyboard: JoypadState) {
        if keyboard[.left] { left.x = -1 }
        if keyboard[.right] { left.x = 1 }
        if keyboard[.up] { left.y = 1 }
        if keyboard[.down] { left.y = -1 }
    }

    /// The answer to a core's analog query; libretro counts down as positive.
    func value(index: UInt32, id: UInt32) -> Int16 {
        switch Int32(bitPattern: index) {
        case RETRO_DEVICE_INDEX_ANALOG_LEFT: Self.axis(left, id)
        case RETRO_DEVICE_INDEX_ANALOG_RIGHT: Self.axis(right, id)
        case RETRO_DEVICE_INDEX_ANALOG_BUTTON:
            switch Int32(bitPattern: id) {
            case RETRO_DEVICE_ID_JOYPAD_L2: Self.scaled(leftTrigger)
            case RETRO_DEVICE_ID_JOYPAD_R2: Self.scaled(rightTrigger)
            default: 0
            }
        default: 0
        }
    }

    private static func axis(_ stick: SIMD2<Float>, _ id: UInt32) -> Int16 {
        switch Int32(bitPattern: id) {
        case RETRO_DEVICE_ID_ANALOG_X: scaled(stick.x)
        case RETRO_DEVICE_ID_ANALOG_Y: scaled(-stick.y)
        default: 0
        }
    }

    private static func scaled(_ value: Float) -> Int16 {
        Int16((min(max(value, -1), 1) * 32767).rounded())
    }
}
