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
    private var copySheet: LocalCopySheet?
    private let app: AppActivating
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
        app: AppActivating,
        showEmulator: @escaping @MainActor (_ consoleKey: String) -> Void
    ) {
        self.showEmulator = showEmulator
        self.app = app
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
        launchService.onWillLaunch = { [weak self] game, context in
            self?.gameWillLaunch(game, context: context)
        }
        launchService.onDidLaunch = { [weak self] game, _, pid in
            self?.gameDidLaunch(game, pid: pid)
        }
        launchService.onLaunchBlocked = { [weak self] reason, context in
            self?.launchBlocked(reason, context: context)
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
        }
    }

    private func gameWillLaunch(_ game: GameDefinition, context: GameLaunchService.Context) {
        playerWindows.isInCabinet = context == .cabinet
        playerWindows.onLaunchFailed = { [weak self] in self?.gameFailed(title: $0, reason: $1, context: context) }
        // The driver forgets aim corrections when its process restarts;
        // resend so stick/pad aim matches the barrel.
        aimCorrectionSync.sync(currentConfig()?.gunCalibration)
        // Light gun games own the gun serial ports (recoil/LEDs); yield the
        // idle player display before the emulator takes over.
        if game.isLightGun {
            gunSerial.suspend(for: "game launch")
        }
        switch context {
        case .desktop:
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
        }
    }

    private func showCopying(
        _ game: GameDefinition, context: GameLaunchService.Context, progress: LocalCopyProgress?, cancel: @escaping () -> Void
    ) {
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
        }
    }

    private func gameDidLaunch(_ game: GameDefinition, pid: Int32) {
        history.recordPlay(of: game.id)
        memory.gameDidStart()
        // The border helper would take the library for the window of a game
        // that OmniEmu shows itself. Those with guns cover the screen.
        sinden.gameDidLaunch(game, pid: playerWindows.hostsGame(ofProcess: pid) ? nil : pid, config: currentConfig())
        overlay.gameDidLaunch(game, pid: pid)
    }

    private func gameEnded(_ game: GameDefinition, context: GameLaunchService.Context) {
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
            if let notice { showAlert(notice, details: String(localized: "Launching it again starts it from the beginning.")) }
        case .cabinet:
            // Game over: take the pad back for cabinet navigation.
            cabinetController.restoreAfterGame()
            if let notice { cabinetController.flashMarquee(notice) }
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
