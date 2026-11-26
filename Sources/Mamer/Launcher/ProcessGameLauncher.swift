import Foundation

/// The one process-backed game launcher: spawns a configured executable,
/// reports termination, and delegates the backend-specific parts (argument
/// list, environment, pre-launch asset preparation, post-exit cleanup) to
/// closures. Console, RetroArch and MAME launches differ only in those
/// closures, so every backend shares the spawn/onFailure/terminate wiring.
@MainActor
final class ProcessGameLauncher: GameLauncher {
    private let executable: String
    private let label: String
    /// Builds the full argument list for a game launch.
    private let buildArguments: (GameDefinition, Bool) -> [String]
    /// Builds the process environment; nil keeps the inherited one.
    private let buildEnvironment: ((GameDefinition, Bool) -> [String: String])?
    /// Runs before spawning, for assets the configured args rely on.
    private let prepareForLaunch: (() -> Void)?
    /// Runs after the process exits (or the spawn fails), to remove
    /// launch-scoped artifacts.
    private let cleanup: (() -> Void)?
    private let processLauncher: ProcessLaunching

    var onTermination: (() -> Void)?

    var isRunning: Bool { processLauncher.isRunning }
    var launchedPID: Int32? { processLauncher.launchedPID }

    init(
        executable: String,
        label: String,
        buildArguments: @escaping (GameDefinition, Bool) -> [String],
        buildEnvironment: ((GameDefinition, Bool) -> [String: String])? = nil,
        prepareForLaunch: (() -> Void)? = nil,
        cleanup: (() -> Void)? = nil,
        processLauncher: ProcessLaunching = ProcessLauncherImpl()
    ) {
        self.executable = executable
        self.label = label
        self.buildArguments = buildArguments
        self.buildEnvironment = buildEnvironment
        self.prepareForLaunch = prepareForLaunch
        self.cleanup = cleanup
        self.processLauncher = processLauncher
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        guard !processLauncher.isRunning else { return false }
        prepareForLaunch?()
        let finish: @MainActor () -> Void = { [weak self] in
            self?.cleanup?()
            self?.onTermination?()
        }
        let onFailure: @MainActor (Error) -> Void = { _ in finish() }
        return processLauncher.launch(
            executable: URL(fileURLWithPath: executable),
            arguments: buildArguments(game, lightGuns),
            workingDirectory: nil,
            environment: buildEnvironment?(game, lightGuns),
            label: label,
            onTermination: { finish() },
            onFailure: onFailure
        )
    }

    func terminate() {
        processLauncher.terminate()
    }
}
