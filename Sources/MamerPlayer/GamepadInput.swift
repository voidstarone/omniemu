import GameController
import GunIdentity
import LibretroPlayerLib

/// Reads the connected gamepads, one per player in connection order.
@MainActor
final class GamepadInput {
    private static let stickThreshold: Float = 0.5

    func states() -> [JoypadState] {
        GCController.controllers()
            .filter { !Self.isGun($0.vendorName) }
            .compactMap(\.extendedGamepad)
            .map(Self.state)
    }

    /// The gun driver also publishes each gun as a stick and as a pad, for
    /// other emulators. Counted here, they would push real pads to later
    /// players.
    private static func isGun(_ name: String?) -> Bool {
        VirtualGunIdentity.slots.contains { slot in
            name == "Mamer Gun \(slot) Stick" || name == "GamePad-\(VirtualGunIdentity.gamePadNumber(slot: slot))"
        }
    }

    /// Buttons map by position: libretro's B is the bottom face button,
    /// which GameController calls A.
    private static func state(of pad: GCExtendedGamepad) -> JoypadState {
        var state = JoypadState()
        state[.b] = pad.buttonA.isPressed
        state[.a] = pad.buttonB.isPressed
        state[.y] = pad.buttonX.isPressed
        state[.x] = pad.buttonY.isPressed
        state[.start] = pad.buttonMenu.isPressed
        state[.select] = pad.buttonOptions?.isPressed ?? false
        state[.l] = pad.leftShoulder.isPressed
        state[.r] = pad.rightShoulder.isPressed
        state[.l2] = pad.leftTrigger.isPressed
        state[.r2] = pad.rightTrigger.isPressed
        state[.l3] = pad.leftThumbstickButton?.isPressed ?? false
        state[.r3] = pad.rightThumbstickButton?.isPressed ?? false
        let stick = pad.leftThumbstick
        state[.up] = pad.dpad.up.isPressed || stick.yAxis.value > stickThreshold
        state[.down] = pad.dpad.down.isPressed || stick.yAxis.value < -stickThreshold
        state[.left] = pad.dpad.left.isPressed || stick.xAxis.value < -stickThreshold
        state[.right] = pad.dpad.right.isPressed || stick.xAxis.value > stickThreshold
        return state
    }
}
