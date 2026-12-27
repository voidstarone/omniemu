import Foundation

/// RPCS3 backend: scans directories for PS3 game folders and disc images,
/// a few folder levels deep, plus the games installed in RPCS3's own
/// dev_hdd0. Titles come from each game's PARAM.SFO, read from inside disc
/// images too; the serial from the folder name or the SFO. Drags .pkg files into RPCS3's installer.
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

    /// How many folder levels below a media directory games are looked
    /// for: archives often unpack to "<archive>/<game> (PS3)/<dump>".
    nonisolated static let scanDepth = 3

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let discFiles: DiscFileReading
    private let fs: FileSystem
    /// RPCS3's own storage; nil lists no installed games.
    private let dataDirectory: RPCS3DataDirectory?

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        discFiles: DiscFileReading = ISO9660FileReaderImpl(),
        dataDirectory: RPCS3DataDirectory? = .macOSDefault(),
        packageInstaller: PackageInstalling? = nil,
        padLayouts: PadLaunchLayouts? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        self.dataDirectory = dataDirectory
        self.packageInstaller = packageInstaller ?? RPCS3PackageInstallerImpl(
            executable: config.executable,
            dataDirectory: dataDirectory ?? .macOSDefault(),
            fs: fs
        )
        let gunConfigWriter = dataDirectory.map { RPCS3GunConfigWriter(dataDirectory: $0, fileSystem: fs) }
        let padProfiles = dataDirectory.map { RPCS3PadProfiles(dataDirectory: $0, fileSystem: fs) }
        let wheelWriter = dataDirectory.map { RPCS3WheelConfigWriter(dataDirectory: $0, fileSystem: fs) }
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
                    players: wheelWriter?.prepareForLaunch(players: players) ?? players
                )
            },
            cleanup: { wheelWriter?.restore() },
            environmentDecorators: [ProcessGameLauncher.gunControllerDecorator, { SDLWiiRemote.environment(base: $0) }]
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.discFiles = discFiles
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
        players: [PlayerPad] = []
    ) -> [String] {
        var arguments = config.extraArgs + (lightGuns ? config.lightgunExtraArgs : [])
        let controllerArguments: [String]
        if lightGuns, game.isLightGun, let gunConfigWriter {
            controllerArguments = gunConfigWriter.installForLaunch(serial: game.serial, players: players)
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
        let source = Source(
            id: id,
            directories: mediaDirectories,
            scanner: mediaScanner,
            discFiles: discFiles,
            fs: fs,
            installedGames: dataDirectory?.installedGamesDirectory
        )
        // Every step here is disk (often network) I/O: run it off the main
        // actor so the UI stays responsive while the folders are walked.
        BackgroundDiskWork.run({ Self.buildGames(from: source) }, then: completion)
    }

    /// What a scan reads from; captured on the main actor, used off it.
    private struct Source: Sendable {
        let id: String
        let directories: [MediaDirectoryConfig]
        let scanner: MediaScanning
        let discFiles: DiscFileReading
        let fs: FileSystem
        let installedGames: URL?
    }

    /// A folder is a game when it holds an EBOOT.BIN in one of the standard
    /// layouts: disc dumps (<dir>/PS3_GAME/USRDIR), digital installs
    /// (<dir>/USRDIR) or a bare EBOOT.BIN.
    nonisolated static func isGameFolder(_ url: URL, fs: FileSystem) -> Bool {
        let layouts = [
            "PS3_GAME/USRDIR/EBOOT.BIN",
            "USRDIR/EBOOT.BIN",
            "EBOOT.BIN",
        ]
        return layouts.contains { fs.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    private nonisolated static func buildGames(from source: Source) -> [GameDefinition] {
        let fs = source.fs
        // Game folders hold thousands of data files; never walk into one
        // looking for disc images or further games.
        let subfolders = SubfolderScan(depth: scanDepth) { isGameFolder($0, fs: fs) }
        var games: [GameDefinition] = []

        // Disc images (RPCS3 mounts .iso directly).
        for media in source.scanner.scan(
            directories: source.directories,
            extensions: ["iso"],
            label: "RPCS3",
            directoryKind: "media",
            subfolders: subfolders
        ) {
            let sfo = sfoData(inImage: media.url, discFiles: source.discFiles)
            let serial = sfo?.titleID.flatMap(DiscSerial.fromBare) ?? DiscSerial.fromFilename(media.name)
            let title = displayTitle(sfo: sfo) ?? DiscNaming.prettify(media.name)
            games.append(game(source: source, media: media, title: title, serial: serial))
        }

        // Game folders (disc dumps and unpacked installs).
        for media in source.scanner.scanFolders(
            directories: source.directories,
            label: "RPCS3",
            subfolders: subfolders,
            isGame: { isGameFolder($0, fs: fs) }
        ) {
            games.append(folderGame(source: source, media: media, sfo: sfoData(in: media.url, fs: fs)))
        }

        games += installedGames(from: source)
        return games
    }

    /// Games installed in RPCS3's dev_hdd0/game. Only whole games (SFO
    /// category "HG") list; updates and add-on data of disc games ("GD"
    /// and data without a PARAM.SFO) share that folder but are not games.
    private nonisolated static func installedGames(from source: Source) -> [GameDefinition] {
        guard let folder = source.installedGames else { return [] }
        let fs = source.fs
        let directory = MediaDirectoryConfig(path: folder.path)
        let entries = (try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return entries
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url -> GameDefinition? in
                guard
                    isGameFolder(url, fs: fs),
                    let sfo = sfoData(in: url, fs: fs),
                    isInstalledGame(sfo)
                else { return nil }
                return folderGame(source: source, media: ScannedMedia(directory: directory, url: url), sfo: sfo)
            }
    }

    /// Whether an installed title is a game rather than an update or data.
    nonisolated static func isInstalledGame(_ sfo: ParamSFOData) -> Bool {
        sfo.category == ParamSFOData.Category.hddGame
    }

    private nonisolated static func folderGame(source: Source, media: ScannedMedia, sfo: ParamSFOData?) -> GameDefinition {
        let serial = DiscSerial.fromBare(media.name)
            ?? sfo?.titleID.flatMap(DiscSerial.fromBare)
            ?? DiscSerial.fromFilename(media.name)
        let title = displayTitle(sfo: sfo) ?? serial ?? DiscNaming.prettify(media.name)
        return game(source: source, media: media, title: title, serial: serial)
    }

    /// The SFO's title made presentable, or nil when it has none. SFO
    /// titles often carry trademark signs ("The Shoot™").
    private nonisolated static func displayTitle(sfo: ParamSFOData?) -> String? {
        guard let title = sfo?.title?
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .trimmingCharacters(in: .whitespaces),
            !title.isEmpty
        else { return nil }
        return DiscNaming.prettify(title)
    }

    private nonisolated static func game(source: Source, media: ScannedMedia, title: String, serial: String?) -> GameDefinition {
        GameDefinition(
            shortName: media.name,
            title: title,
            year: nil,
            publisher: nil,
            systemKey: "\(source.id):\(Self.console.key)",
            systemTitle: Self.console.title,
            emulatorID: source.id,
            mediaURL: media.url,
            serial: serial,
            consoleKey: Self.console.key,
            consoleTitle: Self.console.title,
            isLightGun: LightGunCatalog.isLightGun(consoleKey: Self.console.key, title: title)
        )
    }

    /// A PARAM.SFO is a few kilobytes; anything larger is not one.
    private nonisolated static let maxSFOSize = 64 * 1024

    /// The PARAM.SFO inside a disc image. Disc images of PSN titles wrap a
    /// .pkg instead and have none.
    private nonisolated static func sfoData(inImage url: URL, discFiles: DiscFileReading) -> ParamSFOData? {
        discFiles.contents(ofFile: "PS3_GAME/PARAM.SFO", inImage: url, maxBytes: maxSFOSize)
            .flatMap(ParamSFOReader.read)
    }

    private nonisolated static func sfoData(in gameFolder: URL, fs: FileSystem) -> ParamSFOData? {
        for layout in ["PS3_GAME/PARAM.SFO", "PARAM.SFO"] {
            let url = gameFolder.appendingPathComponent(layout)
            guard let data = try? fs.readData(from: url) else { continue }
            if let parsed = ParamSFOReader.read(data) {
                return parsed
            }
        }
        return nil
    }
}

extension EmulatorBackend {
    static let rpcs3 = EmulatorBackend(
        id: BackendID.rpcs3,
        displayName: "RPCS3",
        makeProvider: { config, deps in
            RPCS3Provider(
                config: config,
                mediaScanner: deps.mediaScanner(for: BackendID.rpcs3),
                padLayouts: deps.padLayouts
            )
        }, consoles: [RPCS3Provider.console],
        imports: MediaImportRule(extensions: ["iso"], folders: true, installExtensions: ["pkg"])
    )
}
