import Foundation

/// A launcher that can be missing something a game needs, such as an
/// emulator core still downloading.
@MainActor
protocol LaunchReadinessChecking: GameLauncher {
    /// Why `game` cannot start right now, worded for the user; nil when it
    /// can.
    func launchProblem(for game: GameDefinition) -> String?
}
