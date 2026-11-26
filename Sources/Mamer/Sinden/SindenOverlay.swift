import Foundation
import SindenHelperLib

/// Remote control for the Sinden border helper: a separate background
/// process that draws the tracking border above everything else. Mamer
/// spawns it once and drives it over the distributed notification center,
/// so the border is independent of the front end's window lifecycle and
/// works for every emulator backend.
@MainActor
final class SindenHelperClient {
    private var thicknessFraction: Double
    private let poster: SindenCommandPosting
    private var helperProcess: Process?
    private var isShowing = false
    /// Emulator process the helper should fit inside the border; nil for a
    /// border-only preview (no game running).
    private var emulatorPID: Int32?

    init(thicknessFraction: Double, poster: SindenCommandPosting = SindenNotificationPoster()) {
        self.thicknessFraction = thicknessFraction
        self.poster = poster
        // The helper posts `ready` once its observer is registered; a show
        // command sent while the helper was still launching was dropped,
        // so repeat the last command when the signal arrives.
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(SindenNotificationNames.ready),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isShowing else { return }
                self.poster.post(.show(thickness: self.thicknessFraction, pid: self.emulatorPID))
            }
        }
    }

    /// Shows the border and, when `pid` names the emulator, fits its window
    /// inside the border.
    func show(pid: Int32? = nil) {
        ensureHelperRunning()
        emulatorPID = pid
        poster.post(.show(thickness: thicknessFraction, pid: pid))
        isShowing = true
    }

    func hide() {
        poster.post(.hide)
        isShowing = false
        emulatorPID = nil
    }

    func updateThickness(_ fraction: Double) {
        thicknessFraction = fraction
        if isShowing {
            poster.post(.show(thickness: fraction, pid: emulatorPID))
        }
    }

    /// Asks the helper to draw nothing and exit. Called when Mamer quits.
    func shutdown() {
        poster.post(.quit)
        helperProcess = nil
    }

    /// Spawns the helper next to the Mamer executable. SwiftPM builds both
    /// products into the same directory; a missing binary is logged and the
    /// commands are still posted in case a helper is already running.
    private func ensureHelperRunning() {
        if let process = helperProcess, process.isRunning { return }
        guard let url = helperURL() else {
            NSLog("Mamer: Sinden helper binary not found next to the Mamer executable; build with `swift build`")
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
            NSLog("Mamer: failed to launch Sinden helper: %@", error.localizedDescription)
        }
    }

    private func helperURL() -> URL? {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let candidates = ["sinden-helper", "SindenHelper"].map { directory.appendingPathComponent($0) }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
