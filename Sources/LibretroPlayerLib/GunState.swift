import CLibretro
import GunIdentity

/// What one light gun does right now.
public struct GunState: Equatable, Sendable {
    /// Where it points, -1...1 from left to right and top to bottom.
    /// Beyond that it points outside the picture.
    public var x = 0.0
    public var y = 0.0
    public var trigger = false
    /// Fires away from the screen, which is how most games reload.
    public var offscreenShot = false
    public var auxiliaryA = false
    public var auxiliaryB = false
    public var start = false
    /// The gun's d-pad and Select; only pads have these.
    public var pad = JoypadState()

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }

    /// Reads an input report of the virtual gun stick the MamerGunHID
    /// driver publishes: [1, x(2), y(2), rx(2), ry(2), buttons, d-pad].
    /// Buttons follow the rules every emulator uses: front barrel is
    /// Start, the magazine shoots off screen.
    public init?(stickReport report: some Collection<UInt8>) {
        let bytes = Array(report)
        guard bytes.count >= 11, bytes[0] == 1 else { return nil }
        func axis(_ offset: Int) -> Double {
            let raw = Double(Int(bytes[offset]) | Int(bytes[offset + 1]) << 8)
            return min(raw / Double(VirtualGunIdentity.axisMaximum), 1) * 2 - 1
        }
        func isSet(_ byte: Int, _ bit: Int) -> Bool { bytes[byte] & (1 << bit) != 0 }
        x = axis(1)
        y = axis(3)
        trigger = isSet(9, 0)
        auxiliaryA = isSet(9, 1)
        offscreenShot = isSet(9, 2)
        start = isSet(9, 3)
        auxiliaryB = isSet(9, 4)
        pad[.select] = isSet(9, 5)
        pad[.up] = isSet(10, 0)
        pad[.down] = isSet(10, 1)
        pad[.right] = isSet(10, 2)
        pad[.left] = isSet(10, 3)
    }

    /// The same gun with its aim measured on a picture that covers
    /// `extent` of the screen instead of all of it.
    public func aimed(atPictureCovering extent: SIMD2<Double>) -> GunState {
        var gun = self
        gun.x /= extent.x
        gun.y /= extent.y
        return gun
    }

    private var isOffscreen: Bool { offscreenShot || abs(x) > 1 || abs(y) > 1 }

    /// The answer to a core's light gun query. Not every core knows the
    /// reload button, so an off-screen shot is also plain aim and trigger.
    func value(forID id: UInt32) -> Int16 {
        func flag(_ value: Bool) -> Int16 { value ? 1 : 0 }
        switch Int32(bitPattern: id) {
        case RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X: return Self.coordinate(x)
        case RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y: return Self.coordinate(y)
        case RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN: return flag(isOffscreen)
        case RETRO_DEVICE_ID_LIGHTGUN_TRIGGER: return flag(trigger || offscreenShot)
        case RETRO_DEVICE_ID_LIGHTGUN_RELOAD: return flag(offscreenShot)
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_A: return flag(auxiliaryA)
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_B: return flag(auxiliaryB)
        case RETRO_DEVICE_ID_LIGHTGUN_START: return flag(start)
        case RETRO_DEVICE_ID_LIGHTGUN_SELECT: return flag(pad[.select])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_UP: return flag(pad[.up])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_DOWN: return flag(pad[.down])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_LEFT: return flag(pad[.left])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_RIGHT: return flag(pad[.right])
        default: return 0
        }
    }

    private static func coordinate(_ value: Double) -> Int16 {
        let scaled = Int16((min(max(value, -1), 1) * 32767).rounded())
        // Nestopia takes 0, the exact centre, for "no aim yet".
        return scaled == 0 ? 1 : scaled
    }
}
