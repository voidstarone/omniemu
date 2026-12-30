import AppKit

/// Reacts to game launches from the library and cabinet mode: hands the
/// guns, pad and Sinden border to the game, arms the in-game overlay, and
/// takes them back when it ends.
@MainActor
final class GameSessionCoordinator {
    private let aimCorrectionSync: GunAimCorrectionSyncing
    private let currentConfig: @MainActor () -> AppConfig?
    private let gunSerial: GunSerialController
    private let sinden: SindenModeCoordinator
    private let overlay: GameOverlayCoordinator
    private let mainWindowController: MainWindowController
    private let cabinetController: CabinetWindowController
    private let history: PlayRecording
    private let memory: GameMemoryRelieving
    private let playerWindows: PlayerWindowHosting
    private let tv: TVPlayRecording
    private let pads: PadRouteFollowing
    private let coinCounter: ArcadeCoinCounting
    /// Put into the running arcade game so far.
    private var coins = 0
    /// A Neo Geo at home takes them for nothing.
    private var isPaidFor = false
    private var copySheet: LocalCopySheet?
    private let app: AppActivating
    private let missingVolumes: MissingVolumeFlow
    private let showEmulator: @MainActor (_ consoleKey: String) -> Void

    init(
        aimCorrectionSync: GunAimCorrectionSyncing,
        currentConfig: @escaping @MainActor () -> AppConfig?,
        gunSerial: GunSerialController,
        sinden: SindenModeCoordinator,
        overlay: GameOverlayCoordinator,
        mainWindowController: MainWindowController,
        cabinetController: CabinetWindowController,
        history: PlayRecording,
        memory: GameMemoryRelieving,
        playerWindows: PlayerWindowHosting,
        tv: TVPlayRecording,
        pads: PadRouteFollowing,
        coinCounter: ArcadeCoinCounting,
        app: AppActivating,
        missingVolumes: MissingVolumeFlow,
        showEmulator: @escaping @MainActor (_ consoleKey: String) -> Void
    ) {
        self.showEmulator = showEmulator
        self.app = app
        self.missingVolumes = missingVolumes
        self.tv = tv
        self.pads = pads
        self.coinCounter = coinCounter
        self.aimCorrectionSync = aimCorrectionSync
        self.currentConfig = currentConfig
        self.gunSerial = gunSerial
        self.sinden = sinden
        self.overlay = overlay
        self.mainWindowController = mainWindowController
        self.cabinetController = cabinetController
        self.history = history
        self.memory = memory
        self.playerWindows = playerWindows
    }

    func attach(to launchService: GameLaunchService) {
        playerWindows.onCoins = { [weak self] in self?.coinsCounted($0) }
        playerWindows.onQuitAsked = { [weak self] in self?.overlay.gameWillQuit() }
        launchService.onWillLaunch = { [weak self] game, context in
            self?.gameWillLaunch(game, context: context)
        }
        launchService.onDidLaunch = { [weak self] game, context, pid in
            self?.gameDidLaunch(game, context: context, pid: pid)
        }
        launchService.onLaunchBlocked = { [weak self] reason, context in
            self?.launchBlocked(reason, context: context)
        }
        launchService.onVolumeMissing = { [weak self] launch, context in
            self?.volumeMissing(launch, context: context)
        }
        launchService.onPreparing = { [weak self, weak launchService] game, context, progress in
            self?.showCopying(game, context: context, progress: progress) { launchService?.cancelPreparation() }
        }
        launchService.onGameEnded = { [weak self] game, context in
            self?.gameEnded(game, context: context)
        }
    }

    /// The built-in player opened, but not the game.
    private func gameFailed(title: String, reason: String, context: GameLaunchService.Context) {
        let message = String(localized: "“\(title)” could not start")
        switch context {
        case .desktop: showAlert(message, details: reason)
        case .cabinet: cabinetController.flashMarquee("\(message): \(reason)")
        case .tv: tv.failed("\(message): \(reason)")
        }
    }

    /// Saved coin by coin, as OmniEmu may quit before the game's end is seen.
    private func coinsCounted(_ total: Int) {
        let new = total - coins
        coins = total
        guard new > 0, isPaidFor else { return }
        Task { [coinCounter] in await coinCounter.add(coins: new) }
    }

    private func gameWillLaunch(_ game: GameDefinition, context: GameLaunchService.Context) {
        coins = 0
        isPaidFor = LibretroSystem.system(forConsoleKey: game.consoleKey)?.isArcade != false
        playerWindows.isInCabinet = context == .cabinet
        playerWindows.isOnTV = context.isOnTV
        playerWindows.onLaunchFailed = { [weak self] in self?.gameFailed(title: $0, reason: $1, context: context) }
        // The guns, pads and windows here stay with the Mac.
        if case .tv = context { return }
        // The driver forgets aim corrections when its process restarts;
        // resend so stick/pad aim matches the barrel.
        aimCorrectionSync.sync(currentConfig()?.gunCalibration)
        // Light gun games own the gun serial ports (recoil/LEDs); yield the
        // idle player display before the emulator takes over.
        if game.isLightGun {
            gunSerial.suspend(for: "game launch")
        }
        switch context {
        case .desktop, .tv:
            break
        case .cabinet:
            // Release the seized pad so the emulator's SDL can open it as
            // player 1 instead of fighting OmniEmu over exclusive access.
            cabinetController.suspendGamepadForGame()
        }
    }

    private func launchBlocked(_ problem: LaunchProblem, context: GameLaunchService.Context) {
        switch context {
        case .desktop: showAlert(problem.message, otherEmulatorFor: problem.consoleKey)
        case .cabinet: cabinetController.flashMarquee(problem.message)
        case .tv: tv.failed(problem.message)
        }
    }

    /// Only the desktop has a pointer and a keyboard for the questions.
    private func volumeMissing(_ launch: BlockedLaunch, context: GameLaunchService.Context) {
        switch context {
        case .desktop: missingVolumes.handle(launch)
        case .cabinet: cabinetController.flashMarquee(MissingVolumeText.short(launch.volume))
        case .tv: tv.failed(MissingVolumeText.short(launch.volume))
        }
    }

    private func showCopying(
        _ game: GameDefinition, context: GameLaunchService.Context, progress: LocalCopyProgress?, cancel: @escaping () -> Void
    ) {
        if case .tv = context { return tv.preparing(progress?.fraction) }
        guard let progress else {
            copySheet?.close()
            copySheet = nil
            return
        }
        switch context {
        case .desktop:
            if copySheet == nil {
                copySheet = LocalCopySheet(
                    heading: String(localized: "Copying \(game.displayTitle) to this Mac…"),
                    on: mainWindowController.window, onCancel: cancel
                )
            }
            copySheet?.show(progress)
        case .cabinet:
            // Launching another game or leaving the cabinet gives it up.
            cabinetController.flashMarquee(String(localized: "Copying: \(Int(progress.fraction * 100))%"))
        case .tv:
            break
        }
    }

    private func gameDidLaunch(_ game: GameDefinition, context: GameLaunchService.Context, pid: Int32) {
        history.recordPlay(of: game.id)
        pads.gameStarted(pid: pid, at: context.isOnTV ? .tv : .mac)
        if case .tv = context { return tv.launched(TVRunningGame(game: game, pid: pid)) }
        memory.gameDidStart()
        // The border helper would take the library for the window of a game
        // that OmniEmu shows itself. Those with guns cover the screen.
        sinden.gameDidLaunch(game, pid: playerWindows.hostsGame(ofProcess: pid) ? nil : pid, config: currentConfig())
        overlay.gameDidLaunch(game, pid: pid)
    }

    private func gameEnded(_ game: GameDefinition, context: GameLaunchService.Context) {
        pads.gameEnded(at: context.isOnTV ? .tv : .mac)
        // Whatever the user does on the Mac meanwhile goes on.
        // Told after two-player cabinets only: the others just add up.
        let inserted = game.isPlayedLinked && coins > 0 ? ArcadeCoins(coins: coins) : nil
        coins = 0
        if case .tv = context { return tv.ended(coins: inserted) }
        memory.gameEnded()
        var unsavedGame: GameDefinition?
        overlay.onPlaceNotSaved = { unsavedGame = $0 }
        overlay.gameEnded()
        sinden.gameEnded()
        if game.isLightGun {
            gunSerial.resume(for: "game launch")
        }
        // Also runs when the emulator fails to start, so the front end is
        // restored instead of staying hidden.
        app.activate()
        let notice = unsavedGame.map { GameOverlayText.placeNotSaved(game: $0.displayTitle) }
        switch context {
        case .desktop:
            mainWindowController.window?.makeKeyAndOrderFront(nil)
            if let notice {
                let advice = String(localized: "Launching it again starts it from the beginning.")
                showAlert(notice, details: ([advice] + (inserted.map { [$0.text] } ?? [])).joined(separator: "\n\n"))
            } else if let inserted {
                showAlert(inserted.text)
            }
        case .cabinet:
            // Game over: take the pad back for cabinet navigation.
            cabinetController.restoreAfterGame()
            if let notice = notice ?? inserted?.text { cabinetController.flashMarquee(notice) }
        case .tv:
            break
        }
    }

    /// - Parameter consoleKey: the console to offer another emulator for.
    private func showAlert(_ message: String, details: String = "", otherEmulatorFor consoleKey: String? = nil) {
        guard let window = mainWindowController.window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        guard let consoleKey else {
            alert.beginSheetModal(for: window)
            return
        }
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Emulator Settings…"))
        alert.beginSheetModal(for: window) { [showEmulator] response in
            if response == .alertSecondButtonReturn { showEmulator(consoleKey) }
        }
    }
}
