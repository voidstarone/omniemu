import Foundation
import GameController

/// What the connected devices are doing right now. Apple's framework gives
/// no serial numbers, so gamepads are told apart by family only.
struct PadState: Equatable, Sendable {
    /// Held controls of every connected family.
    var pressed: [PadFamily: Set<PadControl>] = [:]
    /// Held inputs of wheels and joysticks, by model.
    var joysticks: [JoystickModel: Set<JoystickInput>] = [:]

    /// Held buttons of the light guns, by slot.
    var guns: [Int: Set<PadControl>] = [:]

    /// Held keys, while a rebind screen has the keyboard.
    var keys: Set<KeyInput> = []

    func pressed(on kind: PadKind) -> Set<PadInput> {
        switch kind {
        case .gamepad(let family): return Set((pressed[family] ?? []).map(PadInput.control))
        case .joystick(let model): return Set((joysticks[model] ?? []).map(PadInput.joystick))
        // It moves all the time, so it is read on request (`MouseCapture`).
        case .mouse: return []
        case .keyboard: return Set(keys.map(PadInput.key))
        case .gun(let slot): return Set((guns[slot] ?? []).map(PadInput.control))
        }
    }

    /// Everything held.
    var presses: Set<PadPress> {
        let kinds = pressed.keys.map(PadKind.gamepad) + joysticks.keys.map(PadKind.joystick)
            + guns.keys.map(PadKind.gun) + [.keyboard]
        return Set(kinds.flatMap { kind in pressed(on: kind).map { PadPress(kind: kind, input: $0) } })
    }
}

/// Reports gamepad presses while a rebind screen is open.
@MainActor
protocol PadPressMonitor: AnyObject {
    /// Called with the new state each time it changes.
    var onChange: ((PadState) -> Void)? { get set }
    func start()
    func stop()
}

/// Polls Apple's Game Controller framework, which owns Xbox, PlayStation
/// and Nintendo pads. Polling leaves the pads' change handlers free.
@MainActor
final class PadPressMonitorImpl: PadPressMonitor {
    var onChange: ((PadState) -> Void)?

    private static let stickThreshold: Float = 0.75

    private var pollTask: Task<Void, Never>?
    private var lastState: PadState?

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        lastState = nil
    }

    private func poll() {
        let state = PadState(pressed: GCController.controllers().compactMap(\.extendedGamepad).reduce(into: [:]) {
            $0[PadFamily($1), default: []].formUnion(Self.pressed(on: $1))
        })
        guard state != lastState else { return }
        lastState = state
        onChange?(state)
    }

    private static func pressed(on pad: GCExtendedGamepad) -> Set<PadControl> {
        let buttons: [(PadControl, GCControllerButtonInput?)] = [
            (.south, pad.buttonA), (.east, pad.buttonB), (.west, pad.buttonX), (.north, pad.buttonY),
            (.leftShoulder, pad.leftShoulder), (.rightShoulder, pad.rightShoulder),
            (.leftTrigger, pad.leftTrigger), (.rightTrigger, pad.rightTrigger),
            (.leftStickPress, pad.leftThumbstickButton), (.rightStickPress, pad.rightThumbstickButton),
            (.select, pad.buttonOptions), (.start, pad.buttonMenu),
            (.dpadUp, pad.dpad.up), (.dpadDown, pad.dpad.down),
            (.dpadLeft, pad.dpad.left), (.dpadRight, pad.dpad.right),
        ]
        let sticks: [(PadControl, GCControllerButtonInput)] = [
            (.leftStickUp, pad.leftThumbstick.up), (.leftStickDown, pad.leftThumbstick.down),
            (.leftStickLeft, pad.leftThumbstick.left), (.leftStickRight, pad.leftThumbstick.right),
            (.rightStickUp, pad.rightThumbstick.up), (.rightStickDown, pad.rightThumbstick.down),
            (.rightStickLeft, pad.rightThumbstick.left), (.rightStickRight, pad.rightThumbstick.right),
        ]
        return Set(buttons.compactMap { control, button in button?.isPressed == true ? control : nil })
            // Well over halfway, so a diagonal push reads as neither.
            .union(sticks.compactMap { control, direction in direction.value > stickThreshold ? control : nil })
    }
}
