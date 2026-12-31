import CoreHaptics
import GameController
import LibretroPlayerLib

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
