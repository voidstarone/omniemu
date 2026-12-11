import AppKit

/// Reacts to game launches from the library and cabinet mode: hands the
/// guns, pad and Sinden border to the game and takes them back when it
/// ends.
@MainActor
final class GameSessionCoordinator {
    private let aimCorrectionSync: GunAimCorrectionSyncing
    private let currentConfig: @MainActor () -> AppConfig?
    private let gunSerial: GunSerialController
    private let sinden: SindenModeCoordinator
    private let mainWindowController: MainWindowController
    private let cabinetController: CabinetWindowController

    init(
        aimCorrectionSync: GunAimCorrectionSyncing,
        currentConfig: @escaping @MainActor () -> AppConfig?,
        gunSerial: GunSerialController,
        sinden: SindenModeCoordinator,
        mainWindowController: MainWindowController,
        cabinetController: CabinetWindowController
    ) {
        self.aimCorrectionSync = aimCorrectionSync
        self.currentConfig = currentConfig
        self.gunSerial = gunSerial
        self.sinden = sinden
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

    private func gameDidLaunch(_ game: GameDefinition, pid: Int32) {
        sinden.gameDidLaunch(game, pid: pid, config: currentConfig())
    }

    private func gameEnded(_ game: GameDefinition, context: GameLaunchService.Context) {
        sinden.gameEnded()
        if game.isLightGun {
            gunSerial.resume(for: "game launch")
        }
        // Also runs when the emulator fails to start, so the front end is
        // restored instead of staying hidden.
        NSApp.activate(ignoringOtherApps: true)
        switch context {
        case .desktop:
            mainWindowController.window?.makeKeyAndOrderFront(nil)
        case .cabinet:
            // Game over: take the pad back for cabinet navigation.
            cabinetController.restoreAfterGame()
        }
    }
}
