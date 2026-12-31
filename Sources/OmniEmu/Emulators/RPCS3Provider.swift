import Foundation

/// RPCS3 backend: PS3 game folders and disc images, plus the games
/// installed in RPCS3's own dev_hdd0. Drags .pkg files into RPCS3's
/// installer.
@MainActor
final class RPCS3Provider: PackageInstallingProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "ps3", title: "PlayStation 3")

    let id = BackendID.rpcs3
    let displayName: String
    let launcher: GameLauncher
    let packageInstaller: PackageInstalling

    private let mediaDirectories: [MediaDirectoryConfig]
    private let scanner: ConsoleGameScanning & InstalledGameScanning
    /// RPCS3's own storage; nil lists no installed games.
    private let dataDirectory: RPCS3DataDirectory?

    init(
        config: EmulatorConfig,
        scanner: ConsoleGameScanning & InstalledGameScanning,
        dataDirectory: RPCS3DataDirectory?,
        gunConfigWriter: RPCS3GunConfigWriter?,
        padProfiles: RPCS3PadProfiles?,
        wheelWriter: RPCS3WheelConfigWriter?,
        packageInstaller: PackageInstalling,
        padLayouts: PadLaunchLayouts? = nil,
        wiiRemotes: WiiRemoteFinder,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.dataDirectory = dataDirectory
        self.packageInstaller = packageInstaller
        self.scanner = scanner
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "RPCS3",
            buildArguments: { game, lightGuns in
                let players = padLayouts?.players(for: game, emulator: .rpcs3, executable: config.executable) ?? []
                return Self.launchArguments(
                    for: game,
                    lightGuns: lightGuns,
                    config: config,
                    gunConfigWriter: gunConfigWriter,
                    padProfiles: padProfiles,
                    players: wheelWriter?.prepareForLaunch(players: players) ?? players,
                    gunLayouts: padLayouts?.gunLayouts(of: ConsoleGunCatalog.moveKey, for: game) ?? [:]
                )
            },
            cleanup: { wheelWriter?.restore() },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment,
            environmentDecorators: [
                ProcessGameLauncher.gunControllerDecorator, { SDLWiiRemote.environment(base: $0, finder: wiiRemotes) },
            ]
        )
    }

    /// RPCS3's arguments for one launch. The gun setup goes to light-gun
    /// games only: cabinet mode asks for guns on every game, and the
    /// others need the user's own pad and game settings.
    static func launchArguments(
        for game: GameDefinition,
        lightGuns: Bool,
        config: EmulatorConfig,
        gunConfigWriter: RPCS3GunConfigWriter?,
        padProfiles: RPCS3PadProfiles? = nil,
        players: [PlayerPad] = [],
        gunLayouts: [Int: GunLayout] = [:]
    ) -> [String] {
        var arguments = config.extraArgs + (lightGuns ? config.lightgunExtraArgs : [])
        let controllerArguments: [String]
        if lightGuns, game.isLightGun, let gunConfigWriter {
            controllerArguments = gunConfigWriter.installForLaunch(
                serial: game.serial, players: players, layouts: gunLayouts
            )
        } else {
            controllerArguments = padProfiles?.installForLaunch(serial: game.serial, players: players) ?? []
        }
        // RPCS3 accepts --input-config only together with --no-gui.
        if !controllerArguments.isEmpty, !arguments.contains("--no-gui") {
            arguments.append("--no-gui")
        }
        arguments += controllerArguments
        return arguments + [game.mediaURL.path]
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let id = id
        let directories = mediaDirectories
        let scanner = scanner
        let installed = dataDirectory?.installedGamesDirectory
        // Every step here is disk (often network) I/O: run it off the main
        // actor so the UI stays responsive while the folders are walked.
        Task.detached(priority: .userInitiated) {
            let found = await scanner.games(in: directories) { _ in true } + (installed.map(scanner.installedGames) ?? [])
            await completion(found.map { Self.game(id: id, found: $0) })
        }
    }

    private nonisolated static func game(id: String, found: ConsoleGame) -> GameDefinition {
        GameDefinition(
            shortName: found.media.name,
            title: found.title,
            year: nil,
            publisher: nil,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: found.media.url,
            serial: found.serial,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: LightGunCatalog.isLightGun(consoleKey: console.key, title: found.title)
        )
    }
}

extension EmulatorBackend {
    static let rpcs3 = EmulatorBackend(
        id: BackendID.rpcs3,
        displayName: "RPCS3",
        makeProvider: { config, deps in
            let files = deps.host.files
            let dataDirectory = RPCS3DataDirectory.macOSDefault(home: files.homeDirectory)
            return RPCS3Provider(
                config: config,
                scanner: PS3GameScannerImpl(
                    label: "RPCS3", mediaScanner: deps.mediaScanner(for: BackendID.rpcs3),
                    discFiles: deps.host.gameFiles.discs, fs: files
                ),
                dataDirectory: dataDirectory,
                gunConfigWriter: RPCS3GunConfigWriter(dataDirectory: dataDirectory, fileSystem: files),
                padProfiles: RPCS3PadProfiles(dataDirectory: dataDirectory, fileSystem: files),
                wheelWriter: RPCS3WheelConfigWriter(dataDirectory: dataDirectory, fileSystem: files),
                packageInstaller: RPCS3PackageInstallerImpl(
                    executable: config.executable, dataDirectory: dataDirectory, fs: files,
                    launcher: SupervisedProcessLauncherImpl(clock: deps.host.clock),
                    log: RPCS3LogSourceImpl(logFile: dataDirectory.logFile, files: files),
                    clock: deps.host.clock,
                    readPackage: { PS3PackageReader.read(contentsOf: $0, on: files) }
                ),
                padLayouts: deps.padLayouts,
                wiiRemotes: deps.host.devices.wiiRemotes,
                processLauncher: deps.host.makeProcessLauncher(),
                inheritedEnvironment: deps.host.environment
            )
        }, consoles: [RPCS3Provider.console],
        imports: MediaImportRule(extensions: ["iso"], folders: true, installExtensions: ["pkg"]),
        detection: .app(
            "rpcs3.app", binaries: ["rpcs3"], developerDirectory: "rpcs3",
            extraArgs: ["--no-gui"],
            gameFolders: EmulatorDetection.folders(in: "rpcs3/games.yml") { RPCS3GamesYMLParser.libraryDirectories($0) }
        ),
        menuShortcut: .rpcs3
    )
}
