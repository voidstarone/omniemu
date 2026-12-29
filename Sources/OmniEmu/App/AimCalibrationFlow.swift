import AppKit

/// Fullscreen aim-calibration overlay on the cabinet screen. Samples each
/// gun at five targets, persists the bounds MAME maps to the screen and
/// hands the result to the app.
@MainActor
final class AimCalibrationFlow {
    /// What the flow asks of the app.
    struct Hooks {
        /// The config at the moment calibration finishes (not when it
        /// started), so edits made meanwhile are kept.
        let currentConfig: @MainActor () -> AppConfig?
        /// Applies the config carrying the new calibration.
        let apply: @MainActor (AppConfig) -> Void
        /// Enters cabinet mode after a finished first-run calibration.
        let enterCabinet: @MainActor () -> Void
        /// Enters cabinet mode after the first-run overlay was skipped with
        /// Esc. Must bypass the first-run guard, or the overlay reopens
        /// forever.
        let enterCabinetSkippingCalibration: @MainActor () -> Void
    }

    private static let suspendReason = "aim calibration"

    private let cursors: MultiCursorController
    private let gunSerial: GunSerialController
    private let hooks: Hooks
    private let save: (AppConfig) throws -> Void
    private let app: AppActivating
    private let makeCursorVisibility: () -> any CursorVisibility
    private var controller: GunCalibrationWindowController?

    init(
        cursors: MultiCursorController,
        gunSerial: GunSerialController,
        hooks: Hooks,
        app: AppActivating,
        makeCursorVisibility: @escaping () -> any CursorVisibility,
        save: @escaping (AppConfig) throws -> Void
    ) {
        self.cursors = cursors
        self.gunSerial = gunSerial
        self.hooks = hooks
        self.app = app
        self.makeCursorVisibility = makeCursorVisibility
        self.save = save
    }

    /// With `thenEnterCabinet`, cabinet mode opens when the calibration
    /// finishes (or is skipped with Esc) — the first-run path.
    func start(screenIndex: Int, thenEnterCabinet: Bool) {
        let controller = GunCalibrationWindowController(
            cursors: cursors,
            screenIndex: screenIndex,
            app: app,
            cursorVisibility: makeCursorVisibility()
        ) { [weak self] calibration in
            self?.finished(calibration, thenEnterCabinet: thenEnterCabinet)
        }
        controller.onCancel = { [weak self] in
            self?.cancelled(thenEnterCabinet: thenEnterCabinet)
        }
        self.controller = controller
        // Trigger pulls during aim sampling must not fire the gun: the
        // recoil would disturb the shot being measured.
        gunSerial.suspend(for: Self.suspendReason)
        controller.start()
    }

    private func finished(_ calibration: [Int: GunCalibrationConfig], thenEnterCabinet: Bool) {
        guard let currentConfig = hooks.currentConfig() else { return }
        gunSerial.resume(for: Self.suspendReason)
        let outcome = AimCalibrationPersistence.store(calibration, in: currentConfig, save: save)
        // A failed save still applies in memory: the shots were good, so
        // this session aims correctly; the alert says it will not last.
        hooks.apply(outcome.config)
        NSLog("%@", outcome.logMessage)
        if let saveError = outcome.saveError {
            presentSaveFailure(saveError)
        }
        if thenEnterCabinet {
            hooks.enterCabinet()
        }
    }

    private func cancelled(thenEnterCabinet: Bool) {
        gunSerial.resume(for: Self.suspendReason)
        if thenEnterCabinet {
            // Skipped with Esc: enter anyway. Going back through the
            // first-run guard would reopen this overlay forever.
            hooks.enterCabinetSkippingCalibration()
        }
    }

    private func presentSaveFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Aim calibration could not be saved")
        alert.informativeText = String(localized: "The new calibration is in use now, but it will be lost when OmniEmu quits.\n\n\(error.localizedDescription)")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }
}
