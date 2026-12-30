import GameController
import GunIdentity
import LibretroPlayerLib
import PlayerControl

/// The connected gamepads and what is held on them.
@MainActor
protocol GamepadReading: AnyObject {
    /// In the order they came.
    var connected: [PlayerDevices.Gamepad] { get }
    /// True when a pad came or went since the last time.
    @discardableResult
    func refresh() -> Bool
    /// `sticksAreDpad` lets the left stick stand in for the d-pad, for
    /// consoles without sticks. Nil for a pad that is gone.
    func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput?
}

@MainActor
final class GamepadInput: GamepadReading, ForceFeeling {
    private static let stickThreshold: Float = 0.5

    private var pads: [(id: GamepadID, controller: GCController)] = []
    /// Made when first needed; nil for a pad without motors.
    private var motors: [GamepadID: ExpiringForces?] = [:]

    var connected: [PlayerDevices.Gamepad] {
        pads.map { PlayerDevices.Gamepad(id: $0.id, name: $0.controller.vendorName ?? $0.id.kind) }
    }

    /// Pads keep their number while others come and go, and one that comes
    /// back gets the number that is free.
    func refresh() -> Bool {
        let present = GCController.controllers().filter { $0.extendedGamepad != nil && !Self.isGun($0.vendorName) }
        guard present.count != pads.count || !present.allSatisfy({ pad in pads.contains { $0.controller === pad } }) else { return false }
        for pad in pads where !present.contains(where: { $0 === pad.controller }) { motors[pad.id] = nil }
        pads.removeAll { pad in !present.contains { $0 === pad.controller } }
        for controller in present where !pads.contains(where: { $0.controller === controller }) {
            guard let gamepad = controller.extendedGamepad else { continue }
            let kind = Self.kind(of: gamepad)
            let number = (1...).first { number in !pads.contains { $0.id == GamepadID(kind: kind, number: number) } } ?? 1
            pads.append((GamepadID(kind: kind, number: number), controller))
        }
        return true
    }

    func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        pads.first { $0.id == id }?.controller.extendedGamepad.map { Self.input(of: $0, layout: layout, sticksAreDpad: sticksAreDpad) }
    }

    func feel(_ forces: WheelForces, on id: GamepadID) {
        guard let pad = pads.first(where: { $0.id == id }) else { return }
        let motor = motors[id] ?? GamepadMotor(haptics: pad.controller.haptics).map { ExpiringForces(output: $0) }
        motors[id] = .some(motor)
        motor?.feel(forces)
    }

    func stopForces() { motors.values.forEach { $0?.stop() } }

    /// As `PadFamily` in OmniEmu names them.
    private static func kind(of pad: GCExtendedGamepad) -> String {
        switch pad {
        case is GCDualSenseGamepad: "dualSense"
        case is GCDualShockGamepad: "dualShock4"
        default: "standard"
        }
    }

    private static func input(of pad: GCExtendedGamepad, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput {
        let own = PlayerInput(buttons: state(of: pad), analog: analog(of: pad))
        var input = layout?.input(from: own) ?? own
        guard sticksAreDpad, layout?.usesLeftStickAsSource != true else { return input }
        let stick = pad.leftThumbstick
        if stick.yAxis.value > stickThreshold { input.buttons[.up] = true }
        if stick.yAxis.value < -stickThreshold { input.buttons[.down] = true }
        if stick.xAxis.value < -stickThreshold { input.buttons[.left] = true }
        if stick.xAxis.value > stickThreshold { input.buttons[.right] = true }
        return input
    }

    /// The gun driver also publishes each gun as a stick and as a pad, for
    /// other emulators. Counted here, they would push real pads to later
    /// players.
    private static func isGun(_ name: String?) -> Bool {
        VirtualGunIdentity.slots.contains { slot in
            name == "OmniEmu Gun \(slot) Stick" || name == "GamePad-\(VirtualGunIdentity.gamePadNumber(slot: slot))"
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
        state[.up] = pad.dpad.up.isPressed
        state[.down] = pad.dpad.down.isPressed
        state[.left] = pad.dpad.left.isPressed
        state[.right] = pad.dpad.right.isPressed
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
