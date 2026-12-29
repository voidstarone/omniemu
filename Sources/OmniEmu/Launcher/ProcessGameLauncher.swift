import Foundation

/// The one process-backed game launcher: spawns a configured executable,
/// reports termination, and delegates the backend-specific parts (argument
/// list, environment, pre-launch asset preparation, post-exit cleanup) to
/// closures. Console, RetroArch and MAME launches differ only in those
/// closures, so every backend shares the spawn/onFailure/terminate wiring.
@MainActor
final class ProcessGameLauncher: GameLauncher {
    /// Rewrites the launch environment just before the spawn. Decorators
    /// run in order over the backend's environment (or the inherited one
    /// when the backend supplies none).
    typealias EnvironmentDecorator = ([String: String]) -> [String: String]

    /// What every launch gets unless the caller chooses otherwise: the
    /// virtual gun gamepads' SDL mappings and the HIDAPI hint (see
    /// `gamepadEnvironment`). Kept as the default so every SDL-based
    /// emulator sees the guns; a backend that must not can pass `[]`.
    nonisolated static func gunControllerDecorator(_ environment: [String: String]) -> [String: String] {
        gamepadEnvironment(base: environment)
    }

    private let executable: String
    private let label: String
    /// Builds the full argument list for a game launch.
    private let buildArguments: (GameDefinition, Bool) -> [String]
    /// Builds the process environment; nil keeps the inherited one.
    private let buildEnvironment: ((GameDefinition, Bool) -> [String: String])?
    /// Runs before spawning, for assets the configured args rely on. The
    /// game and gun flags let backends write launch-scoped config (for
    /// example DuckStation's per-game GunCon settings) for this launch.
    private let prepareForLaunch: ((GameDefinition, Bool) -> Void)?
    /// Runs after the process exits (or the spawn fails), to remove
    /// launch-scoped artifacts.
    private let cleanup: (() -> Void)?
    /// Continues suspended games; nil for backends that cannot.
    private let resuming: GameResuming?
    private let processLauncher: ProcessLaunching
    private let inheritedEnvironment: [String: String]
    private let environmentDecorators: [EnvironmentDecorator]

    var onTermination: (() -> Void)?

    var isRunning: Bool { processLauncher.isRunning }
    var launchedPID: Int32? { processLauncher.launchedPID }

    init(
        executable: String,
        label: String,
        buildArguments: @escaping (GameDefinition, Bool) -> [String],
        buildEnvironment: ((GameDefinition, Bool) -> [String: String])? = nil,
        prepareForLaunch: ((GameDefinition, Bool) -> Void)? = nil,
        cleanup: (() -> Void)? = nil,
        resuming: GameResuming? = nil,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String],
        environmentDecorators: [EnvironmentDecorator] = [ProcessGameLauncher.gunControllerDecorator]
    ) {
        self.executable = executable
        self.label = label
        self.buildArguments = buildArguments
        self.buildEnvironment = buildEnvironment
        self.prepareForLaunch = prepareForLaunch
        self.cleanup = cleanup
        self.resuming = resuming
        self.processLauncher = processLauncher
        self.inheritedEnvironment = inheritedEnvironment
        self.environmentDecorators = environmentDecorators
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        guard !processLauncher.isRunning else { return false }
        prepareForLaunch?(game, lightGuns)
        let resumeArguments = resuming?.prepareForLaunch(of: game) ?? []
        let finish: @MainActor () -> Void = { [weak self] in
            self?.cleanup?()
            self?.resuming?.launchEnded(game)
            self?.onTermination?()
        }
        let onFailure: @MainActor (Error) -> Void = { _ in finish() }
        return processLauncher.launch(
            executable: URL(fileURLWithPath: executable),
            arguments: resumeArguments + buildArguments(game, lightGuns),
            workingDirectory: nil,
            environment: launchEnvironment(for: game, lightGuns: lightGuns),
            label: label,
            onTermination: { finish() },
            onFailure: onFailure
        )
    }

    /// The backend's environment (the inherited one when it supplies none)
    /// run through every decorator.
    private func launchEnvironment(for game: GameDefinition, lightGuns: Bool) -> [String: String] {
        let base = buildEnvironment?(game, lightGuns) ?? inheritedEnvironment
        return environmentDecorators.reduce(base) { environment, decorate in decorate(environment) }
    }

    /// Merges the SDL gamecontroller mappings for the virtual gun devices
    /// into a launch environment, so every SDL-based emulator sees the
    /// guns as ordinary gamepads. A caller-supplied
    /// SDL_GAMECONTROLLERCONFIG is kept (ours appended).
    ///
    /// Also turns off SDL's HIDAPI Xbox 360 driver unless the caller set
    /// it: the gun pads carry the Xbox 360 VID/PID, and with an
    /// emulator's MFi option off that driver would claim them and parse
    /// gun reports as Xbox protocol. Real 360 pads still work through
    /// SDL's IOKit backend.
    nonisolated static func gamepadEnvironment(base: [String: String]) -> [String: String] {
        var environment = base
        let mapping = GunGamepadMapping.controllerConfig
        if let existing = environment["SDL_GAMECONTROLLERCONFIG"], !existing.isEmpty {
            environment["SDL_GAMECONTROLLERCONFIG"] = existing + "\n" + mapping
        } else {
            environment["SDL_GAMECONTROLLERCONFIG"] = mapping
        }
        if environment[hidapiXbox360Hint] == nil {
            environment[hidapiXbox360Hint] = "0"
        }
        return environment
    }

    /// SDL hint (read from the environment) gating the HIDAPI Xbox 360 driver.
    nonisolated static let hidapiXbox360Hint = "SDL_JOYSTICK_HIDAPI_XBOX_360"

    func terminate() {
        processLauncher.terminate()
    }
}
