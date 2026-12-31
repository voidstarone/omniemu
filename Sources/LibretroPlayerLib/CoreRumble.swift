import CLibretro
import os

/// The motors of the consoles' own controllers as the core sees them. It may
/// tell of them on threads of its own.
final class CoreRumble: Sendable {
    /// Of one controller, each from 0 to 1.
    private struct Motors {
        var strong = 0.0, weak = 0.0
        /// The strongest since somebody last looked, as shakes may be shorter
        /// than a frame.
        var peak = 0.0

        /// The small motor buzzes more than it shakes.
        var strength: Double { max(strong, weak / 2) }
    }

    private struct State {
        var isUsed = false
        /// By port.
        var motors: [Motors] = []
    }

    /// More than any console has; whatever is above is a mistake.
    private static let ports = 16
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The core has asked how to shake controllers.
    var isUsed: Bool { state.withLock { $0.isUsed } }

    func connect(to interface: UnsafeMutablePointer<retro_rumble_interface>) {
        interface.pointee.set_rumble_state = setRumbleCallback
        state.withLock { $0.isUsed = true }
    }

    /// Lasts until the next call.
    func set(_ effect: retro_rumble_effect, to strength: UInt16, port: Int) -> Bool {
        guard (0 ..< Self.ports).contains(port) else { return false }
        let share = Double(strength) / Double(UInt16.max)
        return state.withLock { state in
            while state.motors.count <= port { state.motors.append(Motors()) }
            switch effect {
            case RETRO_RUMBLE_STRONG: state.motors[port].strong = share
            case RETRO_RUMBLE_WEAK: state.motors[port].weak = share
            default: return false
            }
            state.motors[port].peak = max(state.motors[port].peak, state.motors[port].strength)
            return true
        }
    }

    /// How strongly each controller shook since the last call, by port.
    func take() -> [Double] {
        state.withLock { state in
            let peaks = state.motors.map(\.peak)
            for port in state.motors.indices { state.motors[port].peak = state.motors[port].strength }
            return peaks
        }
    }

    /// For when the machine is suddenly in another place: the core may never
    /// tell that a shake from before is over.
    func rest() { state.withLock { $0.motors = [] } }
}
