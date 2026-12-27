import Foundation

/// Single launch path for the desktop library and cabinet mode. The launcher
/// reports process exit through one callback slot; this service owns that
/// slot for every launch and forwards the result to its owner, so the two
/// entry points can no longer overwrite each other's termination handling.
@MainActor
final class GameLaunchService {
    enum Context: Equatable, Sendable {
        case desktop
        case cabinet
    }

    private let library: GameLibrary

    /// Runs on the main actor after the running checks pass and before the
    /// game process is spawned.
    var onWillLaunch: ((GameDefinition, Context) -> Void)?
    /// Runs on the main actor after a successful spawn, with the game
    /// process PID, so owners can attach to the launched window.
    var onDidLaunch: ((GameDefinition, Context, Int32) -> Void)?
    /// Runs instead of a launch the launcher is not ready for, with the
    /// reason worded for the user.
    var onLaunchBlocked: ((String, Context) -> Void)?
    /// Runs when the game exits, including when the process fails to spawn.
    var onGameEnded: ((GameDefinition, Context) -> Void)?

    init(library: GameLibrary) {
        self.library = library
    }

    /// Whether a launch of `game` can take the cabinet's inserted coins.
    func acceptsCoins(for game: GameDefinition) -> Bool {
        coinLauncher(for: game) != nil
    }

    private func coinLauncher(for game: GameDefinition) -> CoinAcceptingLauncher? {
        guard let launcher = library.launcher(for: game.emulatorID) as? CoinAcceptingLauncher,
              launcher.acceptsCoins(for: game) else { return nil }
        return launcher
    }

    /// Light-gun games always start with their gun configuration; `lightGuns`
    /// asks for it on any other game too (cabinet mode does).
    ///
    /// `credits` are coins inserted at the cabinet; they reach the game
    /// only when `acceptsCoins(for:)` is true for it.
    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, context: Context, credits: Int = 0) -> Bool {
        guard game.available else {
            NSLog("Mamer launch blocked: %@ (%@) media volume not mounted", game.title, game.shortName)
            return false
        }
        guard let launcher = library.launcher(for: game.emulatorID) else { return false }
        // One game at a time across every backend. While a game runs, its
        // own trigger presses still land on the cabinet grid, and a press
        // over another backend's game must not stack a second emulator on
        // top of the running one.
        if library.activeLaunchers.contains(where: { $0.isRunning }) {
            return false
        }
        if let problem = (launcher as? LaunchReadinessChecking)?.launchProblem(for: game) {
            onLaunchBlocked?(problem, context)
            return false
        }

        let lightGuns = lightGuns || game.isLightGun

        onWillLaunch?(game, context)
        launcher.onTermination = { [weak self, weak launcher] in
            launcher?.onTermination = nil
            self?.onGameEnded?(game, context)
        }

        if context == .desktop {
            NSLog("Mamer launch: %@ (%@) guns=%@", game.title, game.shortName, lightGuns ? "yes" : "no")
        }

        let started: Bool
        if credits > 0, let coinLauncher = coinLauncher(for: game) {
            started = coinLauncher.launch(game, lightGuns: lightGuns, credits: credits)
        } else {
            started = launcher.launch(game, lightGuns: lightGuns)
        }
        if started, let pid = launcher.launchedPID {
            onDidLaunch?(game, context, pid)
        }
        if !started {
            switch context {
            case .desktop:
                NSLog("Mamer launch: %@ (%@) failed to start", game.title, game.shortName)
            case .cabinet:
                NSLog("Mamer cabinet launch: %@ (%@) failed to start", game.title, game.shortName)
            }
        }
        return started
    }

    /// Asks every launcher's game to quit; `onGameEnded` follows when the
    /// process exits.
    func terminateRunningGames() {
        for launcher in library.activeLaunchers {
            launcher.terminate()
        }
    }
}
