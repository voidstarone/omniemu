import Foundation

/// Spawns one child process and reports how it ended. Emulator launchers
/// share this so process construction, the running guard, termination
/// wiring, working-directory setup and failure logging live in one place.
@MainActor
protocol ProcessLaunching: AnyObject {
    var isRunning: Bool { get }
    /// PID of the spawned process, or nil before the first launch.
    var launchedPID: Int32? { get }

    /// Starts `executable` with `arguments` and runs it in `workingDirectory`
    /// (defaulting to the executable's directory) when non-nil.
    /// Returns `false` if a process is already running or if spawning fails;
    /// a spawn failure is logged and reported through `onFailure`.
    /// `onTermination` runs on the main actor when the process exits.
    @discardableResult
    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool

    func terminate()
}

/// Production process launcher backed by `Foundation.Process`.
@MainActor
final class ProcessLauncherImpl: ProcessLaunching {
    private var process: Process?

    var isRunning: Bool { process?.isRunning ?? false }
    var launchedPID: Int32? { process?.processIdentifier }

    @discardableResult
    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL? = nil,
        environment: [String: String]? = nil,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        guard process?.isRunning != true else { return false }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // Run next to the executable so emulator-relative data files resolve
        // the same way for every backend.
        process.currentDirectoryURL = workingDirectory ?? executable.deletingLastPathComponent()
        if let environment {
            process.environment = environment
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.process = nil
                onTermination()
            }
        }
        self.process = process

        do {
            try process.run()
            return true
        } catch {
            self.process = nil
            NSLog("Failed to launch %@: %@", label, error.localizedDescription)
            onFailure(error)
            return false
        }
    }

    func terminate() {
        process?.terminate()
    }
}
