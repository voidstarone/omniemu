import Foundation

/// RetroArch backend: games come from RetroArch playlists (.lpl), which
/// carry the game title, the content path and the core to launch it with.
/// Each playlist maps to a console platform via its file/db name, so the
/// filter sidebar separates consoles instead of lumping everything under
/// "RetroArch".
@MainActor
final class RetroArchProvider: EmulatorProvider {
    let id = "retroarch"
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let databaseStore: RetroArchDatabaseStore

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        databaseStore: RetroArchDatabaseStore? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.launcher = RetroArchLauncher(
            executable: config.executable,
            extraArgs: config.extraArgs,
            lightgunExtraArgs: config.lightgunExtraArgs
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.databaseStore = databaseStore ?? RetroArchDatabaseStore(executable: config.executable, fs: fs)
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        completion(buildGames())
    }

    private func buildGames() -> [GameDefinition] {
        let playlists = mediaScanner.scan(
            directories: mediaDirectories,
            extensions: ["lpl"],
            label: "RetroArch",
            directoryKind: "playlist"
        )
        return playlists.flatMap { playlist in
            let console = console(for: playlist)
            let items = Self.parse(playlist.url)
            let database = items.first.flatMap { databaseStore.database(named: $0.dbName) }
            return items.compactMap { item in
                game(from: item, console: console, database: database)
            }
        }
    }

    /// The console a playlist belongs to, from its db_name or file name
    /// ("Sony - PlayStation.lpl"). Unknown playlists group as their own
    /// console so their games still appear in the filter.
    private func console(for playlist: ScannedMedia) -> ConsoleCatalog.Console {
        let name = playlist.url.deletingPathExtension().lastPathComponent
        if let console = ConsoleCatalog.console(forLibretroName: name) {
            return console
        }
        return ConsoleCatalog.Console(key: "unknown-\(name.lowercased())", title: name)
    }

    private func game(
        from item: PlaylistItem,
        console: ConsoleCatalog.Console,
        database: RetroArchDatabase?
    ) -> GameDefinition? {
        guard !item.path.isEmpty else { return nil }
        let label = item.label.isEmpty
            ? URL(fileURLWithPath: item.path).deletingPathExtension().lastPathComponent
            : item.label
        var hints: [String: String] = [:]
        if !item.corePath.isEmpty {
            hints["core"] = item.corePath
        }
        let genre = database?.genre(
            forName: label,
            romFileName: URL(fileURLWithPath: item.path).lastPathComponent,
            crc32: item.crc32.isEmpty ? nil : item.crc32
        )
        return GameDefinition(
            shortName: "\(console.key)/\(label)",
            title: label,
            year: nil,
            publisher: nil,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: URL(fileURLWithPath: item.path),
            consoleKey: console.key,
            consoleTitle: console.title,
            launchHints: hints,
            isLightGun: LightGunCatalog.isLightGun(consoleKey: console.key, title: label),
            genre: genre
        )
    }

    // MARK: - Playlist parsing

    struct PlaylistItem: Equatable, Sendable {
        let path: String
        let label: String
        let corePath: String
        let coreName: String
        let dbName: String
        let crc32: String
    }

    /// Parses a RetroArch .lpl file. The format is JSON v1.4 with an items
    /// array; older field spellings and missing fields degrade to empty.
    nonisolated static func parse(_ url: URL) -> [PlaylistItem] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else { return [] }
        return items.map { item in
            PlaylistItem(
                path: item["path"] as? String ?? "",
                label: item["label"] as? String ?? "",
                corePath: item["core_path"] as? String ?? "",
                coreName: item["core_name"] as? String ?? "",
                dbName: item["db_name"] as? String ?? "",
                crc32: item["crc32"] as? String ?? ""
            )
        }
    }
}

/// Spawns RetroArch with the playlist item's core: the core path rides in
/// `GameDefinition.launchHints`, so the library model stays backend-agnostic.
@MainActor
final class RetroArchLauncher: GameLauncher {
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
        if let core = game.launchHints["core"], !core.isEmpty {
            args += ["-L", core]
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
            label: "RetroArch",
            onTermination: { [weak self] in self?.onTermination?() },
            onFailure: onFailure
        )
    }

    func terminate() {
        processLauncher.terminate()
    }
}
