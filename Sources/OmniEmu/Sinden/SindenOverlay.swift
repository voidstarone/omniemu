import Foundation
import SindenHelperLib

/// The white tracking border light guns need, drawn above everything else.
@MainActor
protocol SindenBorderShowing: AnyObject {
    /// Shows the border and, when `pid` names the emulator, fits its window
    /// inside the border.
    func show(pid: Int32?)
    func hide()
    func updateThickness(_ fraction: Double)
    /// Draws nothing from now on. Called when OmniEmu quits.
    func shutdown()
}

/// Remote control for the Sinden border helper: a separate background
/// process that draws the tracking border above everything else. OmniEmu
/// spawns it once and drives it over the distributed notification center,
/// so the border is independent of the front end's window lifecycle and
/// works for every emulator backend.
@MainActor
final class SindenHelperClient: SindenBorderShowing {
    private var thicknessFraction: Double
    private let poster: SindenCommandPosting
    private let launcher: SindenHelperLaunching
    private var helper: SindenHelperProcess?
    private var isShowing = false
    /// Emulator process the helper should fit inside the border; nil for a
    /// border-only preview (no game running).
    private var emulatorPID: Int32?

    init(
        thicknessFraction: Double,
        launcher: SindenHelperLaunching,
        poster: SindenCommandPosting,
        readiness: SindenReadyObserving
    ) {
        self.launcher = launcher
        self.thicknessFraction = thicknessFraction
        self.poster = poster
        // The helper posts `ready` once its observer is registered; a show
        // command sent while the helper was still launching was dropped,
        // so repeat the last command when the signal arrives.
        readiness.start { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isShowing else { return }
                self.poster.post(.show(thickness: self.thicknessFraction, pid: self.emulatorPID))
            }
        }
    }

    func show(pid: Int32?) {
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

    /// Asks the helper to draw nothing and exit. Called when OmniEmu quits.
    func shutdown() {
        poster.post(.quit)
        helper = nil
    }

    /// Commands are posted even without it: a helper may already be running.
    private func ensureHelperRunning() {
        if let helper, helper.isRunning { return }
        helper = launcher.launch { [weak self] in self?.helper = nil }
    }
}
