import CoreHaptics
import GameController
import IOKit.hid
import LibretroPlayerLib
import PlayerControl

/// Devices that let players feel the game's steering wheel.
@MainActor
protocol ForceFeeling: AnyObject {
    /// To be called every frame while there are any. A device without a motor
    /// or of another kind does nothing.
    func feel(_ forces: WheelForces, on id: GamepadID)
    /// Returns once all motors rest.
    func stopForces()
}

/// The motor of a Logitech wheel. Used from one queue at a time.
final class LogitechWheelMotor: ForceOutput, @unchecked Sendable {
    private let device: IOHIDDevice
    private var commands = LogitechForceCommands()
    private var hasFailed = false

    init(device: IOHIDDevice) { self.device = device }

    func apply(_ forces: WheelForces) {
        for command in commands.commands(for: forces) {
            let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, command, command.count)
            if result != kIOReturnSuccess, !hasFailed {
                hasFailed = true
                NSLog("OmniEmuPlayer: the wheel does not take forces: 0x%08x", result)
            }
        }
    }
}

/// The motors of a gamepad, which can only shake. Used from one queue at a time.
final class GamepadMotor: ForceOutput, @unchecked Sendable {
    private let engine: CHHapticEngine
    private var shaking: CHHapticAdvancedPatternPlayer?

    /// Nil for a pad without motors.
    init?(haptics: GCDeviceHaptics?) {
        guard let engine = haptics?.createEngine(withLocality: .default) else { return nil }
        self.engine = engine
        engine.isAutoShutdownEnabled = true
        engine.playsHapticsOnly = true
    }

    func apply(_ forces: WheelForces) {
        let strength = Float(abs(forces.jolt))
        do {
            guard strength > 0 else {
                try shaking?.stop(atTime: CHHapticTimeImmediate)
                shaking = nil
                return
            }
            let player = try shaking ?? start()
            shaking = player
            try player.sendParameters([
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: strength, relativeTime: 0),
            ], atTime: CHHapticTimeImmediate)
        } catch {
            // The pad may be gone, or its engine asleep; the next jolt tries again.
            shaking = nil
        }
    }

    private func start() throws -> CHHapticAdvancedPatternPlayer {
        try engine.start()
        let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
        ], relativeTime: 0, duration: 1)
        let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
        player.loopEnabled = true
        try player.start(atTime: CHHapticTimeImmediate)
        return player
    }
}
