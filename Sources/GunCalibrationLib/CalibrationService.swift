import Foundation

/// Where the calibration overlay is drawn; implemented by the helper's
/// window controller.
@MainActor
public protocol CalibrationOverlayDisplaying: AnyObject {
    /// Presents the calibration screen on the given display (index into
    /// NSScreen.screens), or hides it for `nil`.
    func present(screenIndex: Int?)
    /// Tears the overlay down (stop HID monitoring, hide). Called by the
    /// service before the process exits so the monitor's unretained
    /// callback contexts are never released while still registered.
    func stop()
}

/// Maps OmniEmu's commands onto the overlay and exits when the OmniEmu
/// process goes away, so a crashed front end never leaves a stray
/// calibration screen behind.
@MainActor
public final class CalibrationService {
    private let display: CalibrationOverlayDisplaying
    private let observer: GunCalibrationCommandObserving
    private let currentParentPID: () -> Int32
    private let exitProcess: (Int32) -> Void
    private let initialParentPID: Int32
    private var watchdog: Timer?

    public init(
        display: CalibrationOverlayDisplaying,
        observer: GunCalibrationCommandObserving,
        currentParentPID: @escaping () -> Int32,
        exitProcess: @escaping (Int32) -> Void
    ) {
        self.display = display
        self.observer = observer
        self.currentParentPID = currentParentPID
        self.exitProcess = exitProcess
        self.initialParentPID = currentParentPID()
    }

    public func start() {
        observer.start { [weak self] command in
            Task { @MainActor [weak self] in
                self?.handle(command)
            }
        }
        // Re-parenting to launchd (pid 1) means OmniEmu died; clean up and
        // leave so the overlay never outlives the front end.
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentParentPID() != self.initialParentPID else { return }
                self.shutdown()
            }
        }
    }

    func handle(_ command: GunCalibrationCommand) {
        switch command {
        case .start(let screenIndex):
            display.present(screenIndex: screenIndex)
        case .dismiss:
            display.present(screenIndex: nil)
        case .quit:
            shutdown()
        }
    }

    private func shutdown() {
        watchdog?.invalidate()
        watchdog = nil
        display.present(screenIndex: nil)
        display.stop()
        exitProcess(0)
    }
}
