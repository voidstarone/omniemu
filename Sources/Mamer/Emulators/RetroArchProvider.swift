import Foundation

/// RetroArch backend: games come from RetroArch playlists (.lpl), which
/// carry the game title, the content path and the core to launch it with.
/// Each playlist maps to a console platform via its file/db name, so the
/// filter sidebar separates consoles instead of lumping everything under
/// "RetroArch".
@MainActor
final class RetroArchProvider: EmulatorProvider {
    let id = BackendID.retroArch
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let databaseStore: RetroArchDatabaseStore
    private let fs: FileSystem

    init(
        config: EmulatorConfig,
        fs: FileSystem,
        padConfig: RetroArchPadConfig,
        mediaScanner: MediaScanning,
        databaseStore: RetroArchDatabaseStore,
        resuming: GameResuming? = nil,
        padLayouts: PadLaunchLayouts? = nil,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "RetroArch",
            buildArguments: { game, lightGuns in
                var args = config.extraArgs
                if lightGuns {
                    args += config.lightgunExtraArgs
                }
                if let core = game.launchHints["core"], !core.isEmpty {
                    args += ["-L", core]
                }
                args += [game.mediaURL.path]
                // The guns bring their own setup.
                guard let padLayouts, !(lightGuns && game.isLightGun),
                      let emulator = PadEmulator.emulator(id: BackendID.retroArch, consoleKey: game.consoleKey) else {
                    return args
                }
                let players = padLayouts.players(for: game, emulator: emulator, executable: config.executable)
                return padConfig.installForLaunch(of: game, players: players, arguments: args,
                                                  multitap: padLayouts.multitap(for: game, emulator: emulator, players: players))
            },
            cleanup: { padConfig.restoreSettings() },
            resuming: resuming,
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
        self.mediaScanner = mediaScanner
        self.databaseStore = databaseStore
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
            let items = Self.parse(playlist.url, fs: fs)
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
    /// Reads through `fs` so playlists follow the injected filesystem.
    nonisolated static func parse(_ url: URL, fs: FileSystem) -> [PlaylistItem] {
        guard let data = try? fs.readData(from: url),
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

extension EmulatorBackend {
    static let retroArch = EmulatorBackend(
        id: BackendID.retroArch,
        displayName: "RetroArch",
        makeProvider: { config, deps in
            RetroArchProvider(
                config: config,
                fs: deps.host.files,
                padConfig: RetroArchPadConfig(
                    settingsFile: RetroArchPadConfig.settingsFile(
                        arguments: config.extraArgs, home: deps.host.files.homeDirectory
                    ),
                    launchDirectory: deps.paths.supportDirectory
                        .appendingPathComponent("retroarch-launch", isDirectory: true),
                    fileSystem: deps.host.files,
                    systemPads: deps.host.devices.systemPads
                ),
                mediaScanner: deps.host.mediaScanner,
                databaseStore: RetroArchDatabaseStore(
                    executable: config.executable, fs: deps.host.files, home: deps.host.files.homeDirectory
                ),
                resuming: deps.resuming,
                padLayouts: deps.padLayouts,
                processLauncher: deps.host.makeProcessLauncher(),
                inheritedEnvironment: deps.host.environment
            )
        }, consoles: [],
        // Whatever its playlists hold.
        unlistedConsoles: ConsoleCatalog.all,
        scansPlatformFolders: false,
        ownFolders: OwnFolders(
            title: String(localized: "Playlist folders"),
            hint: String(localized: "RetroArch's games come from its playlists (.lpl files), which can cover several platforms. It does not scan a platform's own game folders.")
        ),
        // Playlists live in the standard support folder; no settings file
        // lists them. Named even before it exists, so playlists made later
        // are picked up on the next scan.
        detection: .app(
            "RetroArch.app", binaries: ["RetroArch", "retroarch"], developerDirectory: "retroarch",
            extraArgs: ["-f"],
            gameFolders: { [$0.supportFolder("RetroArch/playlists").path] }
        ),
        menuShortcut: .retroArch,
        resumeState: .retroArch
    )
}
