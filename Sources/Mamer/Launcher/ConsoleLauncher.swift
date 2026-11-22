import Foundation

/// Spawns a console emulator with the game's media path as positional
/// argument. PCSX2, DuckStation and RPCS3 all take the disc image (or game
/// folder) this way, so one implementation serves every console backend;
/// only the label differs in logs.
@MainActor
final class ConsoleLauncher: GameLauncher {
    private let executable: String
    private let label: String
    private let extraArgs: [String]
    private let lightgunExtraArgs: [String]
    private let processLauncher: ProcessLaunching
    var onTermination: (() -> Void)?

    var isRunning: Bool { processLauncher.isRunning }
    var launchedPID: Int32? { processLauncher.launchedPID }

    init(
        executable: String,
        label: String,
        extraArgs: [String] = [],
        lightgunExtraArgs: [String] = [],
        processLauncher: ProcessLaunching = ProcessLauncherImpl()
    ) {
        self.executable = executable
        self.label = label
        self.extraArgs = extraArgs
        self.lightgunExtraArgs = lightgunExtraArgs
        self.processLauncher = processLauncher
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        guard !processLauncher.isRunning else { return false }
        var args = extraArgs
        if lightGuns {
            args += lightgunExtraArgs
        }
        args += [game.mediaURL.path]
        let onFailure: @MainActor (Error) -> Void = { [weak self] _ in
            self?.onTermination?()
        }
        return processLauncher.launch(
            executable: URL(fileURLWithPath: executable),
            arguments: args,
            workingDirectory: nil,
            environment: nil,
            label: label,
            onTermination: { [weak self] in self?.onTermination?() },
            onFailure: onFailure
        )
    }

    func terminate() {
        processLauncher.terminate()
    }
}
