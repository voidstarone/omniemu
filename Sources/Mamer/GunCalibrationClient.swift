import AppKit
import GunCalibrationLib

/// Remote control for the gun calibration helper: a separate background
/// process that draws the Retro Shooter crosshair-setting screen. Mamer
/// spawns it on demand and drives it over the distributed notification
/// center, mirroring the Sinden border helper.
@MainActor
final class GunCalibrationClient {
    private let poster: GunCalibrationCommandPosting
    private let launcher: GunCalibrationHelperLaunching
    private var helper: GunCalibrationHelperProcess?

    /// Runs when the helper closes after saving new on-gun calibrations.
    var onSaved: (() -> Void)?
    /// Forwards Esc to the helper while its screen is up.
    private var escapeMonitor: Any?

    /// True while Esc is being caught and forwarded to the helper.
    var isForwardingEscape: Bool { escapeMonitor != nil }

    init(
        poster: GunCalibrationCommandPosting = GunCalibrationNotificationPoster(),
        launcher: GunCalibrationHelperLaunching = GunCalibrationHelperLauncherImpl()
    ) {
        self.poster = poster
        self.launcher = launcher
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.closed), object: nil, queue: .main
        ) { [weak self] note in
            let saved = note.userInfo?["saved"] as? String == "1"
            MainActor.assumeIsolated { self?.helperClosed(saved: saved) }
        }
    }

    /// Spawns the helper (if needed) and presents the calibration overlay
    /// on the given screen.
    func start(screenIndex: Int) {
        if let helper, helper.isRunning {
            poster.post(.start(screenIndex: screenIndex))
            yieldActivation(to: helper)
        } else {
            let started = launcher.launch(screenIndex: screenIndex) { [weak self] in
                self?.helper = nil
                self?.helperClosed(saved: false)
            }
            // No helper, no screen: catching Esc now would swallow the key
            // for the rest of the session, because only the helper closing
            // ends the forwarding.
            guard let started else { return }
            helper = started
            // The helper is not a running application until it has checked
            // in, so yield again once it has.
            yieldActivation(to: started)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, let helper = self.helper else { return }
                self.yieldActivation(to: helper)
            }
        }
        forwardEscape()
    }

    /// macOS often keeps Mamer active even after yielding, so the helper
    /// never sees Esc; catch it here and close the helper's screen.
    private func forwardEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Escape
            MainActor.assumeIsolated { self?.poster.post(.dismiss) }
            return nil
        }
    }

    private func stopForwardingEscape() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func helperClosed(saved: Bool) {
        stopForwardingEscape()
        if saved {
            onSaved?()
        }
    }

    /// macOS only lets an app activate when the active app yields; without
    /// this the overlay never becomes key and Esc does not reach it.
    private func yieldActivation(to helper: GunCalibrationHelperProcess) {
        guard let application = helper.runningApplication else { return }
        NSApp.yieldActivation(to: application)
    }

    /// Asks the helper to exit. Called when Mamer quits.
    func shutdown() {
        poster.post(.quit)
        helper = nil
        stopForwardingEscape()
    }
}
