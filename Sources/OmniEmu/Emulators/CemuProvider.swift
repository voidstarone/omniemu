import Foundation

/// Cemu backend: Wii U games. It sees to gamepads, saves and settings
/// itself, and needs the user's keys for games that are still encrypted.
@MainActor
final class CemuProvider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "wiiu", title: "Wii U")

    let id = BackendID.cemu
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let scanner: ConsoleGameScanning

    init(
        config: EmulatorConfig,
        fs: FileSystem,
        scanner: ConsoleGameScanning,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.scanner = scanner
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "Cemu",
            buildArguments: { game, lightGuns in
                let program = WiiUTitleFolder(at: game.mediaURL, fs: fs)?.program ?? game.mediaURL
                return config.extraArgs + (lightGuns ? config.lightgunExtraArgs : []) + ["-g", program.path]
            },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let id = id
        let directories = mediaDirectories
        let scanner = scanner
        // Every step here is disk (often network) I/O: run it off the main
        // actor so the UI stays responsive while the folders are walked.
        Task.detached(priority: .userInitiated) {
            let found = await scanner.games(in: directories) { _ in true }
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
            isLightGun: false
        )
    }
}

/// Cemu's settings.xml: `<GamePaths>` with an `<Entry>` per folder.
enum CemuSettingsParser {
    static func directoryPaths(_ text: String) -> [String] {
        XMLElementTexts(Data(text.utf8)).texts(at: "GamePaths", "Entry").filter { $0.hasPrefix("/") }
    }
}

extension EmulatorBackend {
    static let cemu = EmulatorBackend(
        id: BackendID.cemu,
        displayName: "Cemu",
        makeProvider: { config, deps in
            let host = deps.host
            return CemuProvider(
                config: config,
                fs: host.files,
                scanner: WiiUGameScannerImpl(label: "Cemu", mediaScanner: deps.mediaScanner(for: BackendID.cemu), fs: host.files),
                processLauncher: host.makeProcessLauncher(),
                inheritedEnvironment: host.environment
            )
        }, consoles: [CemuProvider.console],
        imports: MediaImportRule(extensions: WiiUGameScannerImpl.fileExtensions, folders: true),
        detection: .app(
            "Cemu.app", binaries: ["Cemu"], developerDirectory: "Cemu",
            extraArgs: ["-f"],
            gameFolders: EmulatorDetection.folders(in: "Cemu/settings.xml") { CemuSettingsParser.directoryPaths($0) }
        )
    )
}
