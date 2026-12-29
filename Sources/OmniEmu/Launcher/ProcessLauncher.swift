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
    private let prepare: @MainActor (Process) -> Void

    /// - Parameter prepare: runs just before each process does, to connect
    ///   to it.
    init(prepare: @escaping @MainActor (Process) -> Void = { _ in }) {
        self.prepare = prepare
    }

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
                // The process this handler belongs to, not whatever
                // `self.process` is now: a relaunch can replace the stored
                // process between the exit and this hop, and the stale
                // handler must not clear (or report termination for) the
                // live one.
                guard let self, self.process === process else { return }
                self.process = nil
                onTermination()
            }
        }
        self.process = process
        prepare(process)

        do {
            try process.run()
            return true
        } catch {
            // run() failed, so no termination will ever arrive; clear only
            // if the stored process is still this one.
            if self.process === process {
                self.process = nil
            }
            NSLog("Failed to launch %@: %@", label, error.localizedDescription)
            onFailure(error)
            return false
        }
    }

    func terminate() {
        process?.terminate()
    }
}
