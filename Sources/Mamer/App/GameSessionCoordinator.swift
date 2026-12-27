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

    init(
        aimCorrectionSync: GunAimCorrectionSyncing,
        currentConfig: @escaping @MainActor () -> AppConfig?,
        gunSerial: GunSerialController,
        sinden: SindenModeCoordinator,
        overlay: GameOverlayCoordinator,
        mainWindowController: MainWindowController,
        cabinetController: CabinetWindowController
    ) {
        self.aimCorrectionSync = aimCorrectionSync
        self.currentConfig = currentConfig
        self.gunSerial = gunSerial
        self.sinden = sinden
        self.overlay = overlay
        self.mainWindowController = mainWindowController
        self.cabinetController = cabinetController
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
        launchService.onGameEnded = { [weak self] game, context in
            self?.gameEnded(game, context: context)
        }
    }

    private func gameWillLaunch(_ game: GameDefinition, context: GameLaunchService.Context) {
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
            // player 1 instead of fighting Mamer over exclusive access.
            cabinetController.suspendGamepadForGame()
        }
    }

    private func launchBlocked(_ reason: String, context: GameLaunchService.Context) {
        switch context {
        case .desktop: showAlert(reason)
        case .cabinet: cabinetController.flashMarquee(reason)
        }
    }

    private func gameDidLaunch(_ game: GameDefinition, pid: Int32) {
        sinden.gameDidLaunch(game, pid: pid, config: currentConfig())
        overlay.gameDidLaunch(game, pid: pid)
    }

    private func gameEnded(_ game: GameDefinition, context: GameLaunchService.Context) {
        var unsavedGame: GameDefinition?
        overlay.onPlaceNotSaved = { unsavedGame = $0 }
        overlay.gameEnded()
        sinden.gameEnded()
        if game.isLightGun {
            gunSerial.resume(for: "game launch")
        }
        // Also runs when the emulator fails to start, so the front end is
        // restored instead of staying hidden.
        NSApp.activate(ignoringOtherApps: true)
        let notice = unsavedGame.map { GameOverlayText.placeNotSaved(game: $0.displayTitle) }
        switch context {
        case .desktop:
            mainWindowController.window?.makeKeyAndOrderFront(nil)
            if let notice { showAlert(notice, details: "Launching it again starts it from the beginning.") }
        case .cabinet:
            // Game over: take the pad back for cabinet navigation.
            cabinetController.restoreAfterGame()
            if let notice { cabinetController.flashMarquee(notice) }
        }
    }

    private func showAlert(_ message: String, details: String = "") {
        guard let window = mainWindowController.window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        alert.beginSheetModal(for: window)
    }
}
