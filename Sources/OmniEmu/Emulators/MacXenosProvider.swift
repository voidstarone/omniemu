import Foundation

/// macXenos backend: Xbox 360 games in Xenia Canary's port to Apple silicon.
/// It sees to gamepads, saves and settings itself.
@MainActor
final class MacXenosProvider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "xbox360", title: "Xbox 360")

    let id = BackendID.macXenos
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
            label: "macXenos",
            buildArguments: { game, lightGuns in
                config.extraArgs + (lightGuns ? config.lightgunExtraArgs : []) + [Self.file(opening: game.mediaURL, fs: fs).path]
            },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
    }

    /// A game that is a folder starts by its program.
    private static func file(opening media: URL, fs: FileSystem) -> URL {
        Xbox360GameScannerImpl.isGameFolder(media, fs: fs)
            ? media.appendingPathComponent(Xbox360GameScannerImpl.program, isDirectory: false) : media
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

/// Reads the list of game folders macXenos keeps: `folders = [ '/a', "/b" ]`.
enum MacXenosFolderParser {
    static func directoryPaths(_ text: String) -> [String] {
        guard let list = text.firstMatch(of: /(?m)^\s*folders\s*=\s*\[/) else { return [] }
        var paths: [String] = []
        var rest = text[list.range.upperBound...]
        while let quote = rest.first(where: { !$0.isWhitespace && $0 != "," }), quote == "\"" || quote == "'" {
            rest = rest[rest.index(after: rest.firstIndex(of: quote)!)...]
            guard let path = readString(from: &rest, endingWith: quote) else { return paths }
            paths.append(path)
        }
        return paths
    }

    /// Only text in double quotes has escapes.
    private static func readString(from rest: inout Substring, endingWith quote: Character) -> String? {
        var text = ""
        while let character = rest.popFirst() {
            if character == quote { return text }
            if character == "\\", quote == "\"" {
                guard let escaped = rest.popFirst() else { return nil }
                text.append(escaped)
            } else {
                text.append(character)
            }
        }
        return nil
    }
}

extension EmulatorBackend {
    static let macXenos = EmulatorBackend(
        id: BackendID.macXenos,
        displayName: "macXenos",
        makeProvider: { config, deps in
            let host = deps.host
            return MacXenosProvider(
                config: config,
                fs: host.files,
                scanner: Xbox360GameScannerImpl(
                    label: "macXenos", mediaScanner: deps.mediaScanner(for: BackendID.macXenos),
                    discs: host.gameFiles.xboxDiscs, packages: host.gameFiles.xboxPackages, fs: host.files
                ),
                processLauncher: host.makeProcessLauncher(),
                inheritedEnvironment: host.environment
            )
        }, consoles: [MacXenosProvider.console],
        imports: MediaImportRule(extensions: Xbox360GameScannerImpl.fileExtensions, folders: true),
        detection: .app(
            "macXenos.app", binaries: ["macXenos"], developerDirectory: "macXenos",
            extraArgs: ["--fullscreen=true"],
            gameFolders: EmulatorDetection.folders(in: "macXenos/game_folders.toml") { MacXenosFolderParser.directoryPaths($0) }
        )
    )
}
