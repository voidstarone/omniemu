import Foundation

/// The built-in player: runs games in libretro cores through the
/// bundled MamerPlayer, with no emulator to install. Scans directories for
/// games, plain or zipped; one folder can hold several consoles' games.
@MainActor
final class LibretroProvider: EmulatorProvider {
    nonisolated static let builtInName = "Built-in Player"

    /// What can be dragged in without picking the player for a console.
    nonisolated static let gameExtensions = extensions(of: LibretroSystem.standard)

    private nonisolated static func extensions(of systems: [LibretroSystem]) -> Set<String> {
        systems.reduce(into: ["zip"]) { $0.formUnion($1.extensions) }
    }

    let id = BackendID.libretro
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let identifier: LibretroGameIdentifying
    private let cores: LibretroCoreStore
    private let firmware: LibretroFirmwareStore
    private let systems: [LibretroSystem]

    init(
        config: EmulatorConfig,
        folders: LibretroPlayerFolders,
        cores: LibretroCoreStore,
        firmware: LibretroFirmwareStore? = nil,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        pickedConsoles: [PickedConsole] = [],
        identifier: LibretroGameIdentifying = LibretroGameIdentifierImpl(),
        resuming: GameResuming? = nil,
        processLauncher: ProcessLaunching = ProcessLauncherImpl()
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = Self.directories(own: config.mediaDirectories, picked: pickedConsoles)
        self.cores = cores
        let firmware = firmware ?? LibretroFirmwareStoreImpl(directory: folders.system)
        self.firmware = firmware
        systems = LibretroSystem.enabled(optionalConsoles: pickedConsoles.map(\.key))
        self.identifier = identifier
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.launcher = LibretroLauncher(
            config: config,
            folders: folders,
            cores: cores,
            firmware: firmware,
            resuming: resuming,
            processLauncher: processLauncher
        )
    }

    /// Folders of emulators made for a picked console hold that console's
    /// games, whatever they are called.
    private static func directories(own: [MediaDirectoryConfig], picked: [PickedConsole]) -> [MediaDirectoryConfig] {
        let shared = picked.flatMap { console in
            console.mediaDirectories.map { MediaDirectoryConfig(path: $0.path, group: console.key) }
        }
        let sharedPaths = Set(shared.map(\.path))
        return shared + own.filter { !sharedPaths.contains($0.path) }
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let id = id
        let directories = mediaDirectories
        let scanner = mediaScanner
        let identifier = identifier
        let cores = cores
        let firmware = firmware
        let systems = systems
        // Walking the directories and reading zip listings costs disk
        // (often network) I/O: run it off the main actor.
        BackgroundDiskWork.run({
            var seen = Set<String>()
            return scanner.scan(
                directories: directories,
                extensions: Self.extensions(of: systems),
                label: Self.builtInName,
                directoryKind: "media",
                subfolders: SubfolderScan(depth: 1) { $0.lastPathComponent.lowercased() == "bios" }
            )
            .compactMap { media in
                identifier.system(of: media.url, group: media.directory.group, among: systems)
                    .map { Self.game(id: id, media: media, system: $0) }
            }
            // A game kept both zipped and plain lists once.
            .filter { seen.insert($0.shortName).inserted }
        }, then: { games in
            // Fetched now so the first launch does not have to wait.
            for core in Set(games.compactMap { LibretroSystem.system(forConsoleKey: $0.consoleKey)?.core }) {
                cores.install(core)
            }
            completion(games)
            // Reading a folder of BIOS files off a network drive can take
            // longer than a scan may, so it follows the list.
            BackgroundDiskWork.run({
                for system in systems where games.contains(where: { $0.consoleKey == system.console.key }) {
                    firmware.collect(for: system, near: directories.map {
                        URL(fileURLWithPath: ($0.path as NSString).expandingTildeInPath, isDirectory: true)
                    })
                }
            }, then: { _ in })
        })
    }

    private nonisolated static func game(id: String, media: ScannedMedia, system: LibretroSystem) -> GameDefinition {
        let console = system.console
        let bare = FileNameTags.removing(from: media.name)
        let title = bare.isEmpty ? media.name : bare
        return GameDefinition(
            // The console keeps the NES and Game Boy "Tetris" apart.
            shortName: "\(console.key)/\(media.name)",
            title: title,
            year: nil,
            publisher: nil,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: media.url,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: LightGunCatalog.isLightGun(consoleKey: console.key, title: title)
        )
    }
}

/// Starts MamerPlayer with the core for the game's console.
@MainActor
final class LibretroLauncher: LaunchReadinessChecking {
    private let launcher: ProcessGameLauncher
    private let cores: LibretroCoreStore
    private let firmware: LibretroFirmwareStore

    var isRunning: Bool { launcher.isRunning }
    var launchedPID: Int32? { launcher.launchedPID }
    var onTermination: (() -> Void)? {
        get { launcher.onTermination }
        set { launcher.onTermination = newValue }
    }

    init(
        config: EmulatorConfig,
        folders: LibretroPlayerFolders,
        cores: LibretroCoreStore,
        firmware: LibretroFirmwareStore,
        resuming: GameResuming?,
        processLauncher: ProcessLaunching
    ) {
        self.cores = cores
        self.firmware = firmware
        launcher = ProcessGameLauncher(
            executable: config.executable,
            label: LibretroProvider.builtInName,
            buildArguments: { game, lightGuns in
                guard let system = LibretroSystem.system(forConsoleKey: game.consoleKey),
                      let core = cores.installedCore(system.core) else { return [] }
                // Cabinet mode asks for guns in every game; only a gun game
                // may lose its second pad to one.
                let gun = lightGuns && game.isLightGun
                    ? LibretroLightGun.gun(consoleKey: game.consoleKey, title: game.title)
                    : nil
                return config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + ["--core", core.path, "--game", game.mediaURL.path]
                    + ["--saves", folders.saves(for: game).path, "--states", folders.states(for: game).path]
                    + ["--system", folders.system.path]
                    + (system.hasShortSaves ? ["--short-saves"] : [])
                    + (gun?.arguments ?? [])
                    + LibretroLightGun.portArguments(
                        devices: system.devices.merging(gun?.devices ?? [:]) { _, gun in gun },
                        options: system.options.merging(gun?.options ?? [:]) { _, gun in gun }
                    )
            },
            resuming: resuming,
            processLauncher: processLauncher
        )
    }

    /// Asking also starts (or restarts) the download of a missing core.
    func launchProblem(for game: GameDefinition) -> String? {
        guard let system = LibretroSystem.system(forConsoleKey: game.consoleKey) else {
            return "The built-in player cannot run \(game.consoleTitle) games."
        }
        guard firmware.isReady(system) else {
            return "\(system.console.title) games need the console's BIOS file. "
                + "Put yours in a folder named \"bios\" beside the games, then rescan the library."
        }
        guard cores.installedCore(system.core) == nil else { return nil }
        let failure = cores.failure(of: system.core)
        cores.install(system.core)
        if let failure {
            return "The \(system.core.displayName) core could not be downloaded (\(failure)). Trying again now."
        }
        return "Downloading the \(system.core.displayName) core for \(system.console.title) games. Try again in a moment."
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        guard launchProblem(for: game) == nil else { return false }
        return launcher.launch(game, lightGuns: lightGuns)
    }

    func terminate() { launcher.terminate() }
}

extension EmulatorBackend {
    static let libretro = EmulatorBackend(
        id: BackendID.libretro,
        displayName: LibretroProvider.builtInName,
        makeProvider: { config, deps in
            LibretroProvider(
                config: config,
                folders: LibretroPlayerFolders(paths: deps.paths),
                cores: LibretroCoreStoreImpl(
                    directory: LibretroPlayerFolders(paths: deps.paths).cores,
                    systemDirectory: LibretroPlayerFolders(paths: deps.paths).system
                ),
                mediaScanner: deps.mediaScanner(for: BackendID.libretro),
                pickedConsoles: deps.pickedConsoles,
                resuming: deps.resuming
            )
        }, configuredConsoles: { _, _ in LibretroSystem.standard.map(\.console) },
        imports: MediaImportRule(extensions: LibretroProvider.gameExtensions),
        optionalConsoles: LibretroSystem.optional.map {
            EmulatorBackend.OptionalConsole(console: $0.console, importExtensions: $0.extensions)
        }
    )
}
