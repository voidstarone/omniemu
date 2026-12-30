import Foundation

/// Launch-scoped artifacts created for a running game (the rom shim, the
/// session script), captured by the launcher's argument builder. A separate object so the closure can own the mutable state
/// without capturing the launcher during its own initialization.
final class MAMELaunchShimState: @unchecked Sendable {
    /// Symlink created for the running game's media file, removed when the
    /// process exits. Only set when the file name does not match the set name.
    var activeShim: URL?
    /// Links to the folders with the game's hard disk images, which MAME
    /// looks for beside the set.
    var diskShims: [URL] = []
    /// Directory holding the active shim; prepended to the rompath of the
    /// running game's launch.
    var activeShimDir: String?
    /// Autoboot script for the running game (the cabinet's coins, saving
    /// its place), removed when the process exits. Nil when the launch
    /// needs neither.
    var sessionScript: URL?
    /// Coins to insert into the game being launched.
    var credits = 0

    func clear() {
        activeShim = nil
        diskShims = []
        activeShimDir = nil
        sessionScript = nil
        credits = 0
    }
}

/// Where MAME finds sets: the folders the user chose, and OmniEmu's own.
struct MAMEROMFolders {
    var configured: [String] = []
    var storage: ConsoleStorage?

    /// The folders a launch names. None leaves it to mame.ini, which naming
    /// any would override; so without folders of the user's, OmniEmu's own
    /// are named only for the games in them.
    func searched(for game: GameDefinition) -> [String] {
        guard let storage else { return configured }
        guard !configured.isEmpty || game.mediaURL.path.hasPrefix(storage.root.path + "/") else { return [] }
        let own = [
            storage.games(of: MAMELauncher.arcadeConsoleKey), storage.support(of: MAMELauncher.arcadeConsoleKey),
            storage.support(of: "neogeo"),
        ]
        return configured + own.map(\.path)
    }
}

/// Spawns MAME for a rom and reports when the game process exits. All
/// process wiring lives in `ProcessGameLauncher`; this type contributes the
/// MAME-specific launch strategy: argument building (rompath, ctrlr, light
/// gun args), the rom shim, the session script, the SDL/calibration
/// environment and cleanup of the launch-scoped files.
@MainActor
final class MAMELauncher: CoinAcceptingLauncher {
    /// The shims and the session script live in the temporary directory.
    typealias Disk = FileSystem & SymbolicLinking & TemporaryDirectoryProviding

    private let launcher: ProcessGameLauncher
    private let extraArgs: [String]
    private let lightgunExtraArgs: [String]
    private let romFolders: MAMEROMFolders
    /// Decides whether a game's launch passes the OmniEmu ctrlr file. The
    /// provider wires the layered mapping system in: true for games whose
    /// controller kinds participate, or that carry a per-game override.
    private let ctrlrApplicable: (GameDefinition) -> Bool
    /// Per-gun on-screen axis bounds handed to MAME's IOHID lightgun
    /// provider through env vars, so gun aim covers the screen edge to
    /// edge. Keyed by gun slot.
    private let gunCalibration: [Int: GunCalibrationConfig]?
    private let shimState = MAMELaunchShimState()
    private let suspendScripting: MAMESuspendScripting?
    private let fileSystem: Disk

    var onTermination: (() -> Void)? {
        get { launcher.onTermination }
        set { launcher.onTermination = newValue }
    }

    var isRunning: Bool { launcher.isRunning }
    var launchedPID: Int32? { launcher.launchedPID }

    init(
        executable: String,
        extraArgs: [String] = [],
        lightgunExtraArgs: [String] = [],
        romPath: [String] = [],
        storage: ConsoleStorage? = nil,
        prepareForLaunch: ((GameDefinition) -> Void)? = nil,
        ctrlrApplicable: @escaping (GameDefinition) -> Bool = { _ in false },
        padArguments: @escaping () -> [String] = { [] },
        gunCalibration: [Int: GunCalibrationConfig]? = nil,
        resuming: GameResuming? = nil,
        suspendScripting: MAMESuspendScripting? = nil,
        wiiRemotes: WiiRemoteFinder,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String],
        fileSystem: Disk
    ) {
        self.extraArgs = extraArgs
        self.lightgunExtraArgs = lightgunExtraArgs
        let romFolders = MAMEROMFolders(configured: romPath, storage: storage)
        self.romFolders = romFolders
        self.ctrlrApplicable = ctrlrApplicable
        self.gunCalibration = gunCalibration
        self.suspendScripting = suspendScripting
        self.fileSystem = fileSystem

        // Build the strategy closures from locals only (the shim state
        // carries the mutable part), so nothing captures self before the
        // launcher property is initialized.
        let args = extraArgs
        let lightArgs = lightgunExtraArgs
        let ctrlr = ctrlrApplicable
        let shimState = self.shimState
        let calibration = gunCalibration
        let fs = fileSystem
        let scripting = suspendScripting
        self.launcher = ProcessGameLauncher(
            executable: executable,
            label: "MAME",
            buildArguments: { game, lightGuns in
                // Written here, after `resuming` readied the suspend part.
                shimState.sessionScript = MAMESessionScript.write(
                    parts: [
                        scripting?.script,
                        shimState.credits > 0 ? MAMECoinScript.contents(credits: shimState.credits) : nil,
                    ],
                    fileSystem: fs
                )
                return MAMELauncher.arguments(
                    game: game,
                    lightGuns: lightGuns,
                    shimRomPath: shimState.activeShimDir,
                    romPath: romFolders.searched(for: game),
                    // First, so that the user's own settings win. Guns
                    // move the pointer, which must not play along.
                    extraArgs: padArguments().filter { !lightGuns || $0 != MAMEPadPorts.mouseOption } + args,
                    lightgunExtraArgs: lightArgs,
                    ctrlrApplicable: ctrlr,
                    sessionScriptPath: shimState.sessionScript?.path
                )
            },
            buildEnvironment: { _, _ in
                MAMELauncher.environment(base: inheritedEnvironment, gunCalibration: calibration)
            },
            prepareForLaunch: { game, _ in prepareForLaunch?(game) },
            cleanup: {
                MAMELauncher.cleanupLaunchFiles(shimState, fileSystem: fs)
            },
            resuming: resuming,
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment,
            environmentDecorators: [
                ProcessGameLauncher.gunControllerDecorator, { SDLWiiRemote.environment(base: $0, finder: wiiRemotes) },
            ]
        )
    }

    /// Argument list for a launch, factored out so tests can cover it
    /// without spawning a process. `shimRomPath` is a directory holding a
    /// symlink named after the set; it is searched before the configured
    /// rom paths. When omitted, the shim is created (and remembered for
    /// cleanup) for this game.
    ///
    /// Games the mapping system applies to get the OmniEmu ctrlr so each
    /// player's slot binds its own physical controller. A user-supplied
    /// `-ctrlr` in the configured args wins.
    func buildArguments(game: GameDefinition, lightGuns: Bool, shimRomPath: String? = nil) -> [String] {
        Self.arguments(
            game: game,
            lightGuns: lightGuns,
            shimRomPath: shimRomPath,
            romPath: romFolders.searched(for: game),
            extraArgs: extraArgs,
            lightgunExtraArgs: lightgunExtraArgs,
            ctrlrApplicable: ctrlrApplicable
        )
    }

    /// Pure argument builder shared by the launch strategy and tests.
    static func arguments(
        game: GameDefinition,
        lightGuns: Bool,
        shimRomPath: String?,
        romPath: [String],
        extraArgs: [String],
        lightgunExtraArgs: [String],
        ctrlrApplicable: (GameDefinition) -> Bool,
        sessionScriptPath: String? = nil
    ) -> [String] {
        var args: [String] = []
        var paths = romPath
        if let shimRomPath {
            paths = [shimRomPath] + paths
        } else if let own = paths.firstIndex(where: { isFolder($0, of: game) }) {
            // MAME takes the first copy it finds, which must be the one that
            // was chosen.
            paths.insert(paths.remove(at: own), at: 0)
        }
        if !paths.isEmpty {
            args += ["-rompath", paths.joined(separator: ";")]
        }
        args += [game.launchName] + extraArgs
        if lightGuns {
            args += lightgunExtraArgs
        }
        if lightGuns, ctrlrApplicable(game) {
            // The guns are MAME lightgun devices from the IOHID provider
            // (one per OmniEmuGunHID virtual mouse). Pin the provider and
            // the device class explicitly so a user's ini that still says
            // lightgunprovider auto / lightgun_device mouse cannot fall
            // back to SDL system-pointer guns.
            if !args.contains("-lightgunprovider") {
                args += ["-lightgunprovider", "iohid"]
            }
            if !args.contains("-lightgun_device") {
                args += ["-lightgun_device", "lightgun"]
            }
        }
        if ctrlrApplicable(game), !args.contains("-ctrlr") {
            args += ["-ctrlr", MAMECtrlrConfig.ctrlrName]
        }
        if let sessionScriptPath {
            // MAME runs one autoboot script; a user-configured one wins:
            // the cabinet's coins are not delivered and the game cannot be
            // saved from the overlay.
            if args.contains("-autoboot_script") {
                NSLog("MAMELauncher: -autoboot_script already configured; cabinet coins and saving from the overlay are off")
            } else {
                args += ["-autoboot_script", sessionScriptPath]
            }
        }
        return args
    }

    private static func isFolder(_ path: String, of game: GameDefinition) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path == game.mediaURL.deletingLastPathComponent().standardizedFileURL.path
    }

    /// MAME resolves a set by zip name in the rompath, so a browser
    /// duplicate ("hotd(1).zip") never matches the real set name, and a
    /// zip dragged in from outside the rom directories is not found at all.
    /// Expose the file through a symlink named after the set, without
    /// renaming anything the user owns. Returns the shim directory, or nil
    /// when not needed.
    func makeRomShim(for game: GameDefinition) -> String? {
        let fileBase = game.mediaURL.deletingPathExtension().lastPathComponent
        // No configured rompath: mame.ini decides, nothing to compare.
        let romPath = romFolders.searched(for: game)
        let onRomPath = romPath.isEmpty || romPath.contains { Self.isFolder($0, of: game) }
        guard fileBase != game.launchName || !onRomPath else { return nil }
        guard game.mediaURL.pathExtension.lowercased() == "zip" else { return nil }
        guard fileSystem.fileExists(atPath: game.mediaURL.path) else { return nil }
        let dir = fileSystem.temporaryDirectory.appendingPathComponent("OmniEmuLaunchShims", isDirectory: true)
        let link = dir.appendingPathComponent("\(game.launchName).zip")
        do {
            try fileSystem.createDirectory(at: dir, withIntermediateDirectories: true)
            if fileSystem.fileExists(atPath: link.path) {
                try fileSystem.removeItem(at: link)
            }
            try fileSystem.createSymbolicLink(at: link, withDestinationURL: game.mediaURL)
        } catch {
            NSLog("MAMELauncher: failed to create launch shim for %@: %@", game.id, error.localizedDescription)
            return nil
        }
        shimState.activeShim = link
        shimState.diskShims = linkDisks(of: game, fileBase: fileBase, in: dir)
        shimState.activeShimDir = dir.path
        return dir.path
    }

    /// A copy of the game brings its hard disk images along; without the
    /// links MAME would read them from the rom folder.
    private func linkDisks(of game: GameDefinition, fileBase: String, in dir: URL) -> [URL] {
        let names = [(fileBase, game.launchName)] + (game.cloneOf.map { [($0, $0)] } ?? [])
        return names.compactMap { name, linkName in
            let folder = game.mediaURL.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fileSystem.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
            let link = dir.appendingPathComponent(linkName)
            do {
                // Left over from a run that crashed.
                try? fileSystem.removeItem(at: link)
                try fileSystem.createSymbolicLink(at: link, withDestinationURL: folder)
                return link
            } catch {
                NSLog("MAMELauncher: cannot link the disks in %@: %@", folder.path, error.localizedDescription)
                return nil
            }
        }
    }

    private static func cleanupLaunchFiles(_ state: MAMELaunchShimState, fileSystem: FileSystem) {
        for file in [state.activeShim, state.sessionScript].compactMap({ $0 }) + state.diskShims {
            try? fileSystem.removeItem(at: file)
        }
        state.clear()
    }

    static func environment(
        base: [String: String], gunCalibration: [Int: GunCalibrationConfig]?
    ) -> [String: String] {
        // SDL3 on macOS keeps the title bar in native Space fullscreen;
        // this hint makes fullscreen a borderless window on the current
        // desktop instead, which MAME renders chrome-free.
        var env = base
        env["SDL_VIDEO_MAC_FULLSCREEN_SPACES"] = "0"
        // On-screen gun bounds for the IOHID lightgun provider: the gun
        // camera's FOV is taller than the screen, so the raw Y range only
        // spans part of the virtual range. Per-slot vars; nil leaves the
        // full range.
        if let gunCalibration {
            for (slot, calibration) in gunCalibration {
                env.merge(calibration.environment(slot: slot), uniquingKeysWith: { _, new in new })
            }
        }
        return env
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        launch(game, lightGuns: lightGuns, credits: 0)
    }

    /// Only arcade machines have a coin switch; software-list (console)
    /// games would swallow the credits.
    func acceptsCoins(for game: GameDefinition) -> Bool {
        game.consoleKey == Self.arcadeConsoleKey
    }

    /// Console key MAME arcade sets carry (see `MAMEProvider`).
    nonisolated static let arcadeConsoleKey = "arcade"

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, credits: Int) -> Bool {
        // A second launch while a game runs is rejected by the shared
        // launcher anyway; refuse it here first, before the shim step
        // would replace (and later clean up in place of) the running
        // game's shim.
        guard !launcher.isRunning else { return false }
        // Build the shim before delegating: the argument builder reads it
        // inside the shared launcher, so it must exist (and be remembered)
        // before it is referenced.
        _ = makeRomShim(for: game)
        shimState.credits = acceptsCoins(for: game) ? credits : 0
        return launcher.launch(game, lightGuns: lightGuns)
    }

    func terminate() {
        launcher.terminate()
    }
}
