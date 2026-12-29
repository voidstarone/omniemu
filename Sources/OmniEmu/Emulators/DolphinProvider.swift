import Foundation

/// Dolphin backend: scans directories for GameCube and Wii images. The
/// image itself says which of the two consoles it is for, so both can
/// share a folder, also with other consoles' .iso files.
@MainActor
final class DolphinProvider: EmulatorProvider {
    /// The consoles this backend produces; the filter sidebar and
    /// `ConsoleCatalog` read them, so the titles live here alone.
    nonisolated static let gameCube = ConsoleCatalog.Console(key: "gamecube", title: "GameCube")
    nonisolated static let wii = ConsoleCatalog.Console(key: "wii", title: "Wii")

    /// Formats this backend lists; also what can be dragged in.
    nonisolated static let discExtensions: Set<String> = ["iso", "gcm", "rvz", "wia", "gcz", "ciso", "wbfs", "wad"]

    let id = BackendID.dolphin
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let discReader: NintendoDiscReading

    init(
        config: EmulatorConfig,
        padConfig: DolphinPadConfigWriter,
        mediaScanner: MediaScanning,
        discReader: NintendoDiscReading,
        padLayouts: PadLaunchLayouts? = nil,
        wiiRemotes: WiiRemoteFinder,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "Dolphin",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + ["--exec", game.mediaURL.path]
            },
            prepareForLaunch: { game, lightGuns in
                // Guns are set up in Dolphin itself, on the very remotes
                // the layouts would replace. A real remote aims by itself,
                // but the player must have it on: else the gun stays.
                let usesGuns = lightGuns && game.isLightGun
                let players = usesGuns
                    ? [] : padLayouts?.players(for: game, emulator: .dolphin, executable: config.executable) ?? []
                let chosen = padLayouts?.realControllerPlayers(for: game, emulator: .dolphin) ?? []
                let realRemotes = usesGuns && !chosen.isEmpty ? Array(chosen.prefix(wiiRemotes.attached().count)) : chosen
                padConfig.installForLaunch(of: game, players: players, realRemotes: realRemotes)
            },
            cleanup: { padConfig.removeInstalled() },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
        self.mediaScanner = mediaScanner
        self.discReader = discReader
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let id = id
        let directories = mediaDirectories
        let scanner = mediaScanner
        let reader = discReader
        // Walking the directories and opening each image costs disk
        // (often network) I/O: run it off the main actor.
        BackgroundDiskWork.run({
            scanner.scan(
                directories: directories,
                extensions: Self.discExtensions,
                label: "Dolphin",
                directoryKind: "media",
                subfolders: .unpackedArchives
            )
            .compactMap { media in
                reader.disc(at: media.url).map { Self.game(id: id, media: media, disc: $0) }
            }
        }, then: completion)
    }

    /// The file name without its tags, except the disc number, which keeps
    /// the discs of a set apart. Files named by game id alone, as Wii USB
    /// loaders want them, take the disc's own title.
    nonisolated static func title(for name: String, disc: NintendoDisc) -> String {
        if let gameID = disc.gameID, name.caseInsensitiveCompare(gameID) == .orderedSame {
            return disc.title ?? name
        }
        let title = FileNameTags.removing(from: name)
        guard !title.isEmpty else { return disc.title ?? name }
        let discTag = FileNameTags.tags(in: name).first { $0.wholeMatch(of: /(?i)disc \d+/) != nil }
        return discTag.map { "\(title) (\($0))" } ?? title
    }

    private nonisolated static func game(id: String, media: ScannedMedia, disc: NintendoDisc) -> GameDefinition {
        let console = disc.platform == .wii ? wii : gameCube
        let title = title(for: media.name, disc: disc)
        return GameDefinition(
            shortName: media.name,
            title: title,
            year: nil,
            publisher: nil,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: media.url,
            serial: disc.gameID,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: LightGunCatalog.isLightGun(consoleKey: console.key, title: title)
        )
    }
}

extension EmulatorBackend {
    static let dolphin = EmulatorBackend(
        id: BackendID.dolphin,
        displayName: "Dolphin",
        makeProvider: { config, deps in
            DolphinProvider(
                config: config,
                padConfig: DolphinPadConfigWriter(
                    root: DolphinPadConfigWriter.userDirectory(
                        arguments: config.extraArgs, home: deps.host.files.homeDirectory
                    ),
                    fileSystem: deps.host.files,
                    discReader: deps.host.gameFiles.nintendoDiscs
                ),
                mediaScanner: deps.mediaScanner(for: BackendID.dolphin),
                discReader: deps.host.gameFiles.nintendoDiscs,
                padLayouts: deps.padLayouts,
                wiiRemotes: deps.host.devices.wiiRemotes,
                processLauncher: deps.host.makeProcessLauncher(),
                inheritedEnvironment: deps.host.environment
            )
        }, consoles: [DolphinProvider.gameCube, DolphinProvider.wii],
        imports: MediaImportRule(extensions: DolphinProvider.discExtensions),
        detection: .app(
            "Dolphin.app", binaries: ["Dolphin", "dolphin-emu"], developerDirectory: "dolphin",
            // Batch mode shows the game only and quits with it; asking
            // before stopping would hold that up.
            extraArgs: [
                "--batch",
                "--config", "Dolphin.Display.Fullscreen=True",
                "--config", "Dolphin.Interface.ConfirmStop=False",
            ],
            gameFolders: EmulatorDetection.folders(in: "Dolphin/Config/Dolphin.ini") {
                DolphinConfigParser.directoryPaths($0)
            }
        )
    )
}
