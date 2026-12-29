import Foundation

/// A started Sinden border helper.
@MainActor
protocol SindenHelperProcess: AnyObject {
    var isRunning: Bool { get }
}

/// Starts the Sinden border helper.
@MainActor
protocol SindenHelperLaunching {
    /// Nil when the helper could not be started. `onExit` runs once the
    /// process has ended.
    func launch(onExit: @escaping @MainActor @Sendable () -> Void) -> SindenHelperProcess?
}

@MainActor
final class SindenHelperProcessImpl: SindenHelperProcess {
    private let process: Process

    init(process: Process) {
        self.process = process
    }

    var isRunning: Bool { process.isRunning }
}

/// Launches the helper that ships next to the OmniEmu executable.
@MainActor
struct SindenHelperLauncherImpl: SindenHelperLaunching {
    let files: FileReading
    /// The folder with OmniEmu's helper tools.
    let helpers: URL?

    func launch(onExit: @escaping @MainActor @Sendable () -> Void) -> SindenHelperProcess? {
        guard let url = helperURL() else {
            NSLog("OmniEmu: Sinden helper binary not found next to the OmniEmu executable; build with `swift build`")
            return nil
        }
        let process = Process()
        process.executableURL = url
        process.terminationHandler = { _ in
            Task { @MainActor in onExit() }
        }
        do {
            try process.run()
            return SindenHelperProcessImpl(process: process)
        } catch {
            NSLog("OmniEmu: failed to launch Sinden helper: %@", error.localizedDescription)
            return nil
        }
    }

    private func helperURL() -> URL? {
        guard let helpers else { return nil }
        let candidates = ["sinden-helper", "SindenHelper"].map { helpers.appendingPathComponent($0) }
        return candidates.first { files.isExecutableFile(atPath: $0.path) }
    }
}
