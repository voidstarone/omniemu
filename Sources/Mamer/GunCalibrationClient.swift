import Foundation
import GunCalibrationLib

/// Remote control for the gun calibration helper: a separate background
/// process that draws the Retro Shooter crosshair-setting screen. Mamer
/// spawns it on demand and drives it over the distributed notification
/// center, mirroring the Sinden border helper.
@MainActor
final class GunCalibrationClient {
    private let poster: GunCalibrationCommandPosting
    private var helperProcess: Process?

    init(poster: GunCalibrationCommandPosting = GunCalibrationNotificationPoster()) {
        self.poster = poster
    }

    /// Spawns the helper (if needed) and presents the calibration overlay
    /// on the given screen.
    func start(screenIndex: Int) {
        ensureHelperRunning()
        poster.post(.start(screenIndex: screenIndex))
    }

    /// Asks the helper to exit. Called when Mamer quits.
    func shutdown() {
        poster.post(.quit)
        helperProcess = nil
    }

    private func ensureHelperRunning() {
        if let process = helperProcess, process.isRunning { return }
        guard let url = helperURL() else {
            NSLog("Mamer: gun calibrator binary not found next to the Mamer executable")
            return
        }
        let process = Process()
        process.executableURL = url
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.helperProcess = nil
            }
        }
        do {
            try process.run()
            helperProcess = process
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
