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
    public var auxiliaryC = false
    public var start = false
    /// The gun's d-pad and Select; only pads have these.
    public var pad = JoypadState()
    /// The core fires off-screen shots by itself, and takes the trigger
    /// pulled along with one for something else.
    public var hasOffscreenButton = false

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }

    /// Reads an input report of the virtual gun stick the OmniEmuGunHID
    /// driver publishes: [1, x(2), y(2), rx(2), ry(2), buttons, d-pad].
    public init?(stickReport report: some Collection<UInt8>, layout: GunButtonLayout = .standard) {
        let bytes = Array(report)
        guard bytes.count >= 11, bytes[0] == 1 else { return nil }
        func axis(_ offset: Int) -> Double {
            let raw = Double(Int(bytes[offset]) | Int(bytes[offset + 1]) << 8)
            return min(raw / Double(VirtualGunIdentity.axisMaximum), 1) * 2 - 1
        }
        let held = UInt16(bytes[9]) | UInt16(bytes[10]) << 8
        func does(_ action: GunButtonLayout.Action) -> Bool { layout.isActive(action, held: held) }
        x = axis(1)
        y = axis(3)
        trigger = does(.trigger)
        auxiliaryA = does(.a)
        offscreenShot = does(.offscreen)
        start = does(.start)
        auxiliaryB = does(.b)
        auxiliaryC = does(.c)
        pad[.select] = does(.select)
        pad[.up] = does(.up)
        pad[.down] = does(.down)
        pad[.right] = does(.right)
        pad[.left] = does(.left)
    }

    /// The same gun with its aim measured on the picture instead of the
    /// view that shows it.
    public func aimed(at picture: PicturePlacement) -> GunState {
        var gun = self
        gun.x = (gun.x - picture.center.x) / picture.extent.x
        gun.y = (gun.y - picture.center.y) / picture.extent.y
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
        case RETRO_DEVICE_ID_LIGHTGUN_TRIGGER: return flag(trigger || (offscreenShot && !hasOffscreenButton))
        case RETRO_DEVICE_ID_LIGHTGUN_RELOAD: return flag(offscreenShot)
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_A: return flag(auxiliaryA)
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_B: return flag(auxiliaryB)
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_C: return flag(auxiliaryC)
        case RETRO_DEVICE_ID_LIGHTGUN_START: return flag(start)
        case RETRO_DEVICE_ID_LIGHTGUN_SELECT: return flag(pad[.select])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_UP: return flag(pad[.up])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_DOWN: return flag(pad[.down])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_LEFT: return flag(pad[.left])
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_RIGHT: return flag(pad[.right])
        default: return 0
        }
    }

    /// The answer to a core's pointer query, for guns that stand in for Wii
    /// Remotes. A remote that points away from the television sees no
    /// sensor bar, which the core takes from the very edge of the range.
    func pointerValue(forID id: UInt32) -> Int16 {
        func axis(_ aim: Double) -> Int16 {
            isOffscreen ? Int16.max : Int16((aim * WiiRemotePointer.screenShare * Double(Int16.max)).rounded())
        }
        switch Int32(bitPattern: id) {
        case RETRO_DEVICE_ID_POINTER_X: return axis(x)
        case RETRO_DEVICE_ID_POINTER_Y: return axis(y)
        case RETRO_DEVICE_ID_POINTER_PRESSED: return isOffscreen ? 0 : 1
        default: return 0
        }
    }

    private static func coordinate(_ value: Double) -> Int16 {
        let scaled = Int16((min(max(value, -1), 1) * 32767).rounded())
        // Nestopia takes 0, the exact centre, for "no aim yet".
        return scaled == 0 ? 1 : scaled
    }
}
