import AppKit

/// A started gun calibration helper process.
@MainActor
protocol GunCalibrationHelperProcess: AnyObject {
    var isRunning: Bool { get }
    /// The helper as a running application; nil until it has checked in.
    var runningApplication: NSRunningApplication? { get }
}

/// Starts the gun calibration helper process.
@MainActor
protocol GunCalibrationHelperLaunching {
    /// Spawns the helper showing its screen on `screenIndex`. Returns nil
    /// when the helper could not be started. `onExit` runs once the process
    /// has ended.
    func launch(screenIndex: Int, onExit: @escaping @MainActor @Sendable () -> Void) -> GunCalibrationHelperProcess?
}

@MainActor
final class GunCalibrationHelperProcessImpl: GunCalibrationHelperProcess {
    private let process: Process

    init(process: Process) {
        self.process = process
    }

    var isRunning: Bool { process.isRunning }

    var runningApplication: NSRunningApplication? {
        NSRunningApplication(processIdentifier: process.processIdentifier)
    }
}

/// Launches the `gun-calibrator` binary that ships next to the OmniEmu
/// executable.
@MainActor
final class GunCalibrationHelperLauncherImpl: GunCalibrationHelperLaunching {
    private let files: FileReading

    /// The folder with OmniEmu's helper tools.
    private let helpers: URL?

    nonisolated init(files: FileReading, helpers: URL?) {
        self.files = files
        self.helpers = helpers
    }

    func launch(screenIndex: Int, onExit: @escaping @MainActor @Sendable () -> Void) -> GunCalibrationHelperProcess? {
        guard let url = helperURL() else {
            NSLog("OmniEmu: gun calibrator binary not found next to the OmniEmu executable")
            return nil
        }
        let process = Process()
        process.executableURL = url
        // A fresh helper gets the screen on its command line: a
        // notification posted now would arrive before it listens.
        process.arguments = ["--helper", "--screen", String(screenIndex)]
        process.terminationHandler = { _ in
            Task { @MainActor in onExit() }
        }
        do {
            try process.run()
            return GunCalibrationHelperProcessImpl(process: process)
        } catch {
            NSLog("OmniEmu: failed to launch gun calibrator: %@", error.localizedDescription)
            return nil
        }
    }

    private func helperURL() -> URL? {
        guard let helpers else { return nil }
        let url = helpers.appendingPathComponent("gun-calibrator")
        return files.isExecutableFile(atPath: url.path) ? url : nil
    }
}
