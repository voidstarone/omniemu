import Foundation

/// Runs one game of any backend. Providers hand out their own implementation.
/// `lightGuns: true` tells the launcher to pass its backend-specific light
/// gun configuration (device args, multimouse, ...) to the game process.
@MainActor
protocol GameLauncher: AnyObject {
    var isRunning: Bool { get }
    /// PID of the running game process, when launched successfully.
    var launchedPID: Int32? { get }
    /// Called on the main actor when the game process exits. A launch that
    /// fails to start the emulator also calls this, so owners can restore
    /// any state (cabinet gamepad, windows) they changed for the game.
    var onTermination: (() -> Void)? { get set }
    /// Starts a game. Returns `false` when a game is already running or the
    /// emulator could not be started. A spawn failure calls `onTermination`.
    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool
    func terminate()
}
