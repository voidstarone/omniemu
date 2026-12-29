import Darwin
import Foundation

/// Freezes and thaws the running game. Emulators read gamepads directly, so
/// overlay navigation would otherwise also steer the game behind it.
@MainActor
protocol GameProcessPausing: AnyObject {
    func pause(pid: Int32)
    func resume(pid: Int32)
}

/// Job-control signals work for every backend without its cooperation. A
/// stopped process holds SIGTERM back until it continues, so callers must
/// resume a game before asking it to quit.
@MainActor
final class SignalGameProcessPausingImpl: GameProcessPausing {
    func pause(pid: Int32) { send(SIGSTOP, to: pid) }
    func resume(pid: Int32) { send(SIGCONT, to: pid) }

    private func send(_ signal: Int32, to pid: Int32) {
        // 0 and negative values address whole process groups.
        guard pid > 0 else { return }
        if kill(pid, signal) != 0 {
            NSLog("OmniEmu overlay: signal %d to game %d failed: %@", signal, pid, String(cString: strerror(errno)))
        }
    }
}
