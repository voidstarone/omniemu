import GameController
import GunIdentity
import LibretroPlayerLib

/// Reads the connected gamepads, one per player in connection order.
@MainActor
final class GamepadInput {
    private static let stickThreshold: Float = 0.5

    /// `sticksAreDpad` lets the left stick stand in for the d-pad, for
    /// consoles without sticks.
    func states(sticksAreDpad: Bool) -> [(buttons: JoypadState, analog: AnalogState)] {
        GCController.controllers()
            .filter { !Self.isGun($0.vendorName) }
            .compactMap(\.extendedGamepad)
            .map { (Self.state(of: $0, sticksAreDpad: sticksAreDpad), Self.analog(of: $0)) }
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
    private static func state(of pad: GCExtendedGamepad, sticksAreDpad: Bool) -> JoypadState {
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
        state[.up] = pad.dpad.up.isPressed
        state[.down] = pad.dpad.down.isPressed
        state[.left] = pad.dpad.left.isPressed
        state[.right] = pad.dpad.right.isPressed
        guard sticksAreDpad else { return state }
        let stick = pad.leftThumbstick
        if stick.yAxis.value > stickThreshold { state[.up] = true }
        if stick.yAxis.value < -stickThreshold { state[.down] = true }
        if stick.xAxis.value < -stickThreshold { state[.left] = true }
        if stick.xAxis.value > stickThreshold { state[.right] = true }
        return state
    }

    private static func analog(of pad: GCExtendedGamepad) -> AnalogState {
        var state = AnalogState()
        state.left = SIMD2(pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value)
        state.right = SIMD2(pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value)
        state.leftTrigger = pad.leftTrigger.value
        state.rightTrigger = pad.rightTrigger.value
        return state
    }
}
