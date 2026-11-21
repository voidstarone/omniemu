import Foundation

/// Spawns MAME for a rom and reports when the game process exits.
@MainActor
final class MAMELauncher: GameLauncher {
    private let executable: String
    private let extraArgs: [String]
    private let lightgunExtraArgs: [String]
    private let romPath: [String]
    /// Runs before spawning, for assets the configured args rely on (e.g. the
    /// generated fallback bezel when `-fallback_artwork` is configured).
    private let prepareForLaunch: (() -> Void)?
    private let processLauncher: ProcessLaunching
    /// Symlink created for the running game's media file, removed when the
    /// process exits. Only set when the file name does not match the set name.
    private var activeShim: URL?
    var onTermination: (() -> Void)?

    var isRunning: Bool { processLauncher.isRunning }
    var launchedPID: Int32? { processLauncher.launchedPID }

    init(
        executable: String,
        extraArgs: [String] = [],
        lightgunExtraArgs: [String] = [],
        romPath: [String] = [],
        prepareForLaunch: (() -> Void)? = nil,
        processLauncher: ProcessLaunching = ProcessLauncherImpl()
    ) {
        self.executable = executable
        self.extraArgs = extraArgs
        self.lightgunExtraArgs = lightgunExtraArgs
        self.romPath = romPath
        self.prepareForLaunch = prepareForLaunch
        self.processLauncher = processLauncher
    }

    /// Argument list for a launch, factored out so tests can cover it
    /// without spawning a process. `shimRomPath` is a directory holding a
    /// symlink named after the set; it is searched before the configured
    /// rom paths.
    func buildArguments(game: GameDefinition, lightGuns: Bool, shimRomPath: String? = nil) -> [String] {
        var args: [String] = []
        var paths = romPath
        if let shimRomPath {
            paths = [shimRomPath] + paths
        }
        if !paths.isEmpty {
            args += ["-rompath", paths.joined(separator: ";")]
        }
        args += [game.shortName] + extraArgs
        if lightGuns {
            args += lightgunExtraArgs
        }
        return args
    }

    /// MAME resolves a set by zip name in the rompath, so a browser
    /// duplicate ("hotd(1).zip") never matches the real set name. Expose the
    /// file through a symlink named after the set, without renaming anything
    /// the user owns. Returns the shim directory, or nil when not needed.
    func makeRomShim(for game: GameDefinition) -> String? {
        let fileBase = game.mediaURL.deletingPathExtension().lastPathComponent
        guard fileBase != game.shortName else { return nil }
        guard game.mediaURL.pathExtension.lowercased() == "zip" else { return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: game.mediaURL.path) else { return nil }
        let dir = fm.temporaryDirectory.appendingPathComponent("MamerLaunchShims", isDirectory: true)
        let link = dir.appendingPathComponent("\(game.shortName).zip")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: link.path) {
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: game.mediaURL)
        } catch {
            NSLog("MAMELauncher: failed to create launch shim for %@: %@", game.id, error.localizedDescription)
            return nil
        }
        activeShim = link
        return dir.path
    }

    private func cleanupShim() {
        guard let link = activeShim else { return }
        try? FileManager.default.removeItem(at: link)
        activeShim = nil
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        guard !processLauncher.isRunning else { return false }
        let exeURL = URL(fileURLWithPath: executable)
        // Generate any assets the configured arguments reference before MAME
        // looks them up.
        prepareForLaunch?()
        let shimRomPath = makeRomShim(for: game)
        // SDL3 on macOS keeps the title bar in native Space fullscreen;
        // this hint makes fullscreen a borderless window on the current
        // desktop instead, which MAME renders chrome-free.
        var env = ProcessInfo.processInfo.environment
        env["SDL_VIDEO_MAC_FULLSCREEN_SPACES"] = "0"
        let onFailure: @MainActor (Error) -> Void = { [weak self] _ in
            // A failed spawn is a failed launch: restore the owner's state
            // the same way a normal exit does.
            self?.cleanupShim()
            self?.onTermination?()
        }
        return processLauncher.launch(
            executable: exeURL,
            arguments: buildArguments(game: game, lightGuns: lightGuns, shimRomPath: shimRomPath),
            workingDirectory: nil,
            environment: env,
            label: "MAME",
            onTermination: { [weak self] in
                self?.cleanupShim()
                self?.onTermination?()
            },
            onFailure: onFailure
        )
    }

    func terminate() {
        processLauncher.terminate()
    }
}

/// Spawns PCSX2 with a disc image as positional argument.
@MainActor
final class PCSX2Launcher: GameLauncher {
    private let executable: String
    private let extraArgs: [String]
    private let lightgunExtraArgs: [String]
    private let processLauncher: ProcessLaunching
    var onTermination: (() -> Void)?

    var isRunning: Bool { processLauncher.isRunning }
    var launchedPID: Int32? { processLauncher.launchedPID }

    init(
        executable: String,
        extraArgs: [String] = [],
        lightgunExtraArgs: [String] = [],
        processLauncher: ProcessLaunching = ProcessLauncherImpl()
    ) {
        self.executable = executable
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
            label: "PCSX2",
            onTermination: { [weak self] in self?.onTermination?() },
            onFailure: onFailure
        )
    }

    func terminate() {
        processLauncher.terminate()
    }
}
