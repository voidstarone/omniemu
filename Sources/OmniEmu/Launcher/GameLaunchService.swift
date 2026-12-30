import Foundation

/// Why a game cannot start, worded for the user.
struct LaunchProblem: Equatable {
    let message: String
    /// The console whose choice of emulator would get around it.
    var consoleKey: String?
}

/// A launch that waits for a volume to be connected.
struct BlockedLaunch {
    let game: GameDefinition
    let volume: MissingVolume
    /// Launches the game again, the way it was asked for.
    let retry: @MainActor () -> Void
}

/// Single launch path for the desktop library and cabinet mode. The launcher
/// reports process exit through one callback slot; this service owns that
/// slot for every launch and forwards the result to its owner, so the two
/// entry points can no longer overwrite each other's termination handling.
@MainActor
final class GameLaunchService {
    enum Context: Equatable, Sendable {
        case desktop
        case cabinet
        /// Played on the TV at an IPv4 address, out of sight here.
        case tv(address: String)

        var isOnTV: Bool { if case .tv = self { true } else { false } }
    }

    private let library: GameLibrary
    /// Who cabinet mode launches a linked game for; nil plays it alone.
    private let linkedPlay: LinkedPlayChoosing?

    /// Runs on the main actor after the running checks pass and before the
    /// game process is spawned.
    var onWillLaunch: ((GameDefinition, Context) -> Void)?
    /// Runs on the main actor after a successful spawn, with the game
    /// process PID, so owners can attach to the launched window.
    var onDidLaunch: ((GameDefinition, Context, Int32) -> Void)?
    /// Runs instead of a launch the launcher is not ready for, with the
    /// reason worded for the user.
    var onLaunchBlocked: ((LaunchProblem, Context) -> Void)?
    /// Runs instead of a launch whose game is on a volume that is not
    /// connected.
    var onVolumeMissing: ((BlockedLaunch, Context) -> Void)?
    /// Runs when the game exits, including when the process fails to spawn.
    var onGameEnded: ((GameDefinition, Context) -> Void)?

    /// Runs while a game is being copied to this Mac, and with nil once
    /// that is over, however it went.
    var onPreparing: ((GameDefinition, Context, LocalCopyProgress?) -> Void)?

    /// A game whose volume is looked for, or that is being copied to this
    /// Mac, before it starts.
    private struct Preparation {
        let id = UUID()
        let game: GameDefinition
        let context: Context
        let task: Task<Void, Never>
    }

    /// Looks for a game's volume at every launch; nil trusts the last scan.
    private let volumes: GameVolumeChecking?
    private let localGames: LocalGameStoring?
    /// Whether the user wants the game copied off a network drive.
    private let copiesToLocal: (GameDefinition) -> Bool
    /// For games in folders of their own that are not copied.
    private let tidyFolders: LocalGameStoring?
    /// Whether a game may look through its own folder.
    private let readsOwnFolder: (GameDefinition) -> Bool
    private var preparation: Preparation?
    private var idleWork: [() -> Void] = []

    init(
        library: GameLibrary,
        linkedPlay: LinkedPlayChoosing? = nil,
        volumes: GameVolumeChecking? = nil,
        localGames: LocalGameStoring? = nil,
        tidyFolders: LocalGameStoring? = nil,
        copiesToLocal: @escaping (GameDefinition) -> Bool = { _ in false },
        readsOwnFolder: @escaping (GameDefinition) -> Bool = { _ in false }
    ) {
        self.library = library
        self.linkedPlay = linkedPlay
        self.volumes = volumes
        self.localGames = localGames
        self.tidyFolders = tidyFolders
        self.readsOwnFolder = readsOwnFolder
        self.copiesToLocal = copiesToLocal
    }

    /// A game runs, or is about to.
    var isBusy: Bool { preparation != nil || !library.activeLaunchers.isEmpty }

    /// Runs `work` now, or once the running game has ended.
    func whenIdle(_ work: @escaping () -> Void) {
        if isBusy {
            idleWork.append(work)
        } else {
            work()
        }
    }

    private func runIdleWork() {
        let work = idleWork
        idleWork = []
        work.forEach { $0() }
    }

    /// Whether `game` can be played on a TV.
    func canStream(_ game: GameDefinition) -> Bool {
        (library.launcher(for: game.emulatorID) as? StreamingLauncher)?.canStream(game) == true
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
    ///
    /// A game on another volume, or one that is copied to this Mac first,
    /// starts later; `onStart` runs when a game really started, `onFailure`
    /// when it could not after all. Launching another game meanwhile gives
    /// this one up, which runs neither.
    @discardableResult
    func launch(
        _ game: GameDefinition, lightGuns: Bool, context: Context, credits: Int = 0,
        onStart: (() -> Void)? = nil, onFailure: (() -> Void)? = nil
    ) -> Bool {
        let game = context == .cabinet ? cabinetVariant(of: game) : game
        guard let volumes, LibraryVolumeTracker.volumeRoot(game.mediaURL.path) != nil else {
            guard game.available else {
                NSLog("OmniEmu launch blocked: %@ (%@) media volume not mounted", game.title, game.shortName)
                return false
            }
            return launchReachable(
                game, lightGuns: lightGuns, context: context, credits: credits, onStart: onStart, onFailure: onFailure
            )
        }
        guard idleLauncher(for: game) != nil, preparation?.game.id != game.id else { return false }
        dropPreparation()
        findVolume(of: game, with: volumes, context: context) { [weak self] missing in
            guard let self else { return }
            if let missing {
                NSLog("OmniEmu launch blocked: %@ (%@) media volume not mounted", game.title, game.shortName)
                let retry: @MainActor () -> Void = { [weak self] in
                    self?.launch(
                        game, lightGuns: lightGuns, context: context, credits: credits, onStart: onStart, onFailure: onFailure
                    )
                }
                self.onVolumeMissing?(BlockedLaunch(game: game, volume: missing, retry: retry), context)
            } else if self.launchReachable(
                game, lightGuns: lightGuns, context: context, credits: credits, onStart: onStart, onFailure: onFailure
            ) {
                return
            }
            onFailure?()
        }
        return true
    }

    /// Launches a game whose volume is connected.
    private func launchReachable(
        _ game: GameDefinition, lightGuns: Bool, context: Context, credits: Int,
        onStart: (() -> Void)?, onFailure: (() -> Void)?
    ) -> Bool {
        guard let launcher = readyLauncher(for: game, context: context), preparation?.game.id != game.id else { return false }
        dropPreparation()
        guard let store = store(for: game) else {
            return start(game, file: game, with: launcher, lightGuns: lightGuns, context: context, credits: credits, onStart: onStart)
        }
        prepare(game, in: store, context: context, onFailure: onFailure) { [weak self] local in
            // The emulator may have changed while the game was copied.
            guard let self, let launcher = self.readyLauncher(for: game, context: context) else { return false }
            return self.start(
                game, file: local, with: launcher, lightGuns: lightGuns, context: context, credits: credits, onStart: onStart
            )
        }
        return true
    }

    /// Copies leave out what is in the way as well.
    private func store(for game: GameDefinition) -> LocalGameStoring? {
        if copiesToLocal(game), let localGames { return localGames }
        return readsOwnFolder(game) ? tidyFolders : nil
    }

    /// The cabinet has one way to launch a game, so Get Info says how.
    private func cabinetVariant(of game: GameDefinition) -> GameDefinition {
        guard let linked = game.linkedVariant, linkedPlay?.playsLinked(game) == true else { return game }
        return linked
    }

    /// Gives up the copy a game waits for.
    func cancelPreparation() {
        guard preparation != nil else { return }
        dropPreparation()
        runIdleWork()
    }

    private func dropPreparation() {
        guard let preparation else { return }
        preparation.task.cancel()
        self.preparation = nil
        onPreparing?(preparation.game, preparation.context, nil)
    }

    /// Calls `found` with the volume when it is missing, unless the launch
    /// was given up meanwhile.
    private func findVolume(
        of game: GameDefinition, with volumes: GameVolumeChecking, context: Context, found: @escaping (MissingVolume?) -> Void
    ) {
        let task = Task { [weak self] in
            let missing = await volumes.missingVolume(of: game.mediaURL)
            guard let self, !Task.isCancelled else { return }
            self.preparation = nil
            found(missing)
            if !self.isBusy { self.runIdleWork() }
        }
        preparation = Preparation(game: game, context: context, task: task)
    }

    private func prepare(
        _ game: GameDefinition, in localGames: LocalGameStoring, context: Context, onFailure: (() -> Void)?,
        start: @escaping (GameDefinition) -> Bool
    ) {
        var isCurrent: () -> Bool = { false }
        let task = Task { [weak self] in
            var problem: String?
            var local: GameDefinition?
            do {
                local = try await localGames.localGame(for: game) { progress in
                    if isCurrent() { self?.onPreparing?(game, context, progress) }
                }
            } catch {
                problem = error.localizedDescription
            }
            guard let self, isCurrent() else {
                // Given up just as the copy was done.
                if local != nil { localGames.gameEnded(game) }
                return
            }
            self.preparation = nil
            self.onPreparing?(game, context, nil)
            if let local {
                if !start(local) {
                    localGames.gameEnded(game)
                    onFailure?()
                }
            } else if let problem {
                self.onLaunchBlocked?(LaunchProblem(message: problem), context)
                onFailure?()
            }
            if !self.isBusy { self.runIdleWork() }
        }
        let preparation = Preparation(game: game, context: context, task: task)
        self.preparation = preparation
        isCurrent = { [weak self] in self?.preparation?.id == preparation.id }
    }

    /// nil while any game runs.
    private func idleLauncher(for game: GameDefinition) -> GameLauncher? {
        guard let launcher = library.launcher(for: game.emulatorID) else { return nil }
        // One game at a time across every backend. While a game runs, its
        // own trigger presses still land on the cabinet grid, and a press
        // over another backend's game must not stack a second emulator on
        // top of the running one.
        if library.activeLaunchers.contains(where: { $0.isRunning }) {
            return nil
        }
        return launcher
    }

    private func readyLauncher(for game: GameDefinition, context: Context) -> GameLauncher? {
        guard let launcher = idleLauncher(for: game) else { return nil }
        if let problem = (launcher as? LaunchReadinessChecking)?.launchProblem(for: game) {
            onLaunchBlocked?(LaunchProblem(message: problem, consoleKey: game.consoleKey), context)
            return nil
        }
        return launcher
    }

    /// - Parameter file: `game`, with the file the emulator is to open.
    private func start(
        _ game: GameDefinition, file: GameDefinition, with launcher: GameLauncher,
        lightGuns: Bool, context: Context, credits: Int, onStart: (() -> Void)?
    ) -> Bool {
        let lightGuns = lightGuns || game.isLightGun

        onWillLaunch?(game, context)
        launcher.onTermination = { [weak self, weak launcher] in
            launcher?.onTermination = nil
            self?.localGames?.gameEnded(game)
            self?.tidyFolders?.gameEnded(game)
            self?.onGameEnded?(game, context)
            self?.runIdleWork()
        }

        if context != .cabinet {
            NSLog("OmniEmu launch: %@ (%@) guns=%@", game.title, game.shortName, lightGuns ? "yes" : "no")
        }

        let started: Bool
        if case .tv(let address) = context {
            started = (launcher as? StreamingLauncher)?.launch(file, lightGuns: lightGuns, onTV: address) == true
        } else if credits > 0, let coinLauncher = coinLauncher(for: game) {
            started = coinLauncher.launch(file, lightGuns: lightGuns, credits: credits)
        } else {
            started = launcher.launch(file, lightGuns: lightGuns)
        }
        if started, let pid = launcher.launchedPID {
            onDidLaunch?(game, context, pid)
        }
        if started {
            onStart?()
        } else {
            switch context {
            case .desktop, .tv:
                NSLog("OmniEmu launch: %@ (%@) failed to start", game.title, game.shortName)
            case .cabinet:
                NSLog("OmniEmu cabinet launch: %@ (%@) failed to start", game.title, game.shortName)
            }
        }
        return started
    }

    /// Asks every launcher's game to quit; `onGameEnded` follows when the
    /// process exits.
    func terminateRunningGames() {
        cancelPreparation()
        for launcher in library.activeLaunchers {
            launcher.terminate()
        }
    }
}
