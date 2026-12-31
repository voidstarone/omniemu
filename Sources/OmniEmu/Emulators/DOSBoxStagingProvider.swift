import Foundation

/// DOSBox Staging backend: lists zipped DOS games and unpacked game
/// folders (`DOSGameScannerImpl`). A zip unpacks on its first launch into a
/// writable drive (`DOSGameWorkspace`); the program to run is chosen from the
/// drive's files at each launch (`DOSProgramPicker`), so a game installed by
/// its own installer on the first launch runs directly on the next.
@MainActor
final class DOSBoxStagingProvider: EmulatorProvider {
    let id = BackendID.dosboxStaging
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let scanner: ConsoleGameScanning

    init(
        config: EmulatorConfig,
        workspace: DOSGameWorkspace,
        scanner: ConsoleGameScanning,
        fs: FileSystem,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.scanner = scanner
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "DOSBox Staging",
            buildArguments: { game, lightGuns in
                let driveRoot = workspace.driveRoot(for: game.mediaURL)
                let plan = DOSProgramPicker.plan(
                    for: DOSGameTree.listing(of: driveRoot, fs: fs),
                    gameName: game.shortName
                )
                return config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + DOSBoxCommandLine.arguments(driveRoot: driveRoot, plan: plan)
            },
            prepareForLaunch: { game, _ in
                // The program is chosen from the unpacked files, so the
                // drive must exist before the arguments are built.
                workspace.prepare(game.mediaURL)
            },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        Task {
            completion(await scanner.games(in: mediaDirectories) { _ in true }.map { Self.game(id: id, $0) })
        }
    }

    private static func game(id: String, _ found: ConsoleGame) -> GameDefinition {
        let console = DOSGameScannerImpl.console
        return GameDefinition(
            shortName: found.media.name,
            title: found.title,
            year: found.facts?.year,
            publisher: found.facts?.publisher,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: found.media.url,
            serial: nil,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: false,
            genre: found.facts?.genre
        )
    }
}

extension EmulatorBackend {
    static let dosboxStaging = EmulatorBackend(
        id: BackendID.dosboxStaging,
        displayName: "DOSBox Staging",
        makeProvider: { config, deps in
            let host = deps.host
            return DOSBoxStagingProvider(
                config: config,
                workspace: DOSGameWorkspaceImpl(
                    directory: DOSGameWorkspaceImpl.defaultDirectory(paths: deps.paths),
                    fs: host.files,
                    extractor: DittoArchiveExtractorImpl(files: host.files, runner: host.processes)
                ),
                scanner: DOSGameScannerImpl.standard(
                    label: "DOSBox Staging", mediaScanner: deps.mediaScanner(for: BackendID.dosboxStaging), deps: deps
                ),
                fs: host.files,
                processLauncher: deps.host.makeProcessLauncher(),
                inheritedEnvironment: deps.host.environment
            )
        }, consoles: [DOSGameScannerImpl.console],
        imports: MediaImportRule(extensions: DOSGameScannerImpl.archiveExtensions, folders: true),
        // No settings file lists game folders; the user adds them.
        detection: .app(
            "DOSBox Staging.app", binaries: ["dosbox"], developerDirectory: "dosbox-staging",
            extraArgs: ["--fullscreen"]
        )
    )
}
