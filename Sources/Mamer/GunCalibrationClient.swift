import AppKit
import GunCalibrationLib

/// Remote control for the gun calibration helper: a separate background
/// process that draws the Retro Shooter crosshair-setting screen. Mamer
/// spawns it on demand and drives it over the distributed notification
/// center, mirroring the Sinden border helper.
@MainActor
final class GunCalibrationClient {
    private let poster: GunCalibrationCommandPosting
    private var helperProcess: Process?

    /// Runs when the helper closes after saving new on-gun calibrations.
    var onSaved: (() -> Void)?
    /// Forwards Esc to the helper while its screen is up.
    private var escapeMonitor: Any?

    init(poster: GunCalibrationCommandPosting = GunCalibrationNotificationPoster()) {
        self.poster = poster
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
        if let process = helperProcess, process.isRunning {
            poster.post(.start(screenIndex: screenIndex))
            yieldActivation(to: process)
        } else {
            // A fresh helper gets the screen on its command line: a
            // notification posted now would arrive before it listens.
            launchHelper(screenIndex: screenIndex)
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

    private func helperClosed(saved: Bool) {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if saved {
            onSaved?()
        }
    }

    /// macOS only lets an app activate when the active app yields; without
    /// this the overlay never becomes key and Esc does not reach it.
    private func yieldActivation(to process: Process) {
        guard let helper = NSRunningApplication(processIdentifier: process.processIdentifier) else { return }
        NSApp.yieldActivation(to: helper)
    }

    /// Asks the helper to exit. Called when Mamer quits.
    func shutdown() {
        poster.post(.quit)
        helperProcess = nil
    }

    private func launchHelper(screenIndex: Int) {
        guard let url = helperURL() else {
            NSLog("Mamer: gun calibrator binary not found next to the Mamer executable")
            return
        }
        let process = Process()
        process.executableURL = url
        process.arguments = ["--helper", "--screen", String(screenIndex)]
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.helperProcess = nil
                self?.helperClosed(saved: false)
            }
        }
        do {
            try process.run()
            helperProcess = process
            // The helper is not a running application until it has checked
            // in, so yield again once it has.
            yieldActivation(to: process)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.yieldActivation(to: process)
            }
        } catch {
            NSLog("Mamer: failed to launch gun calibrator: %@", error.localizedDescription)
        }
    }

    private func helperURL() -> URL? {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let url = directory.appendingPathComponent("gun-calibrator")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }
}
