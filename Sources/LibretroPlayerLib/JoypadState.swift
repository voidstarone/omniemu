import CLibretro

/// The buttons of libretro's standard pad (a SNES-style layout: B is the
/// bottom face button, A the right one).
public enum JoypadButton: Int, CaseIterable, Sendable {
    case b, y, select, start, up, down, left, right, a, x, l, r, l2, r2, l3, r3
}

/// The buttons held on one player's pad.
public struct JoypadState: Equatable, Sendable {
    /// One bit per `JoypadButton`, the format cores read in one call.
    public private(set) var mask: UInt16 = 0

    public init(_ pressed: Set<JoypadButton> = []) {
        for button in pressed { self[button] = true }
    }

    init(mask: UInt16) { self.mask = mask }

    public subscript(button: JoypadButton) -> Bool {
        get { mask & (1 << button.rawValue) != 0 }
        set {
            if newValue {
                mask |= 1 << button.rawValue
            } else {
                mask &= ~(1 << button.rawValue)
            }
        }
    }

    public func union(_ other: JoypadState) -> JoypadState {
        var result = self
        result.mask |= other.mask
        return result
    }

    /// The answer to a core's query for `id`: one button, or all of them.
    func value(forID id: UInt32) -> Int16 {
        if id == UInt32(RETRO_DEVICE_ID_JOYPAD_MASK) { return Int16(bitPattern: mask) }
        guard let button = JoypadButton(rawValue: Int(id)) else { return 0 }
        return self[button] ? 1 : 0
    }
}
