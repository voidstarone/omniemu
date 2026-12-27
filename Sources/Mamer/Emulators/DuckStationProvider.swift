import Foundation

/// DuckStation backend: scans directories for PlayStation disc images.
/// CUE/BIN pairs list once (the cue wins); serials come from the disc
/// image where readable, and PBP archives contribute their embedded title.
@MainActor
final class DuckStationProvider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "psx", title: "PlayStation")

    let id = BackendID.duckStation
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let metadataReader: DiscMetadataReading
    private let gameDB: DuckStationGameDB
    private let fs: FileSystem

    /// Disc image formats this backend lists; also what can be dragged in.
    nonisolated static let discExtensions: Set<String> = ["cue", "chd", "pbp", "iso", "img", "bin"]

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil,
        gameDB: DuckStationGameDB? = nil,
        gunConfigurator: EmulatorGunConfigurator? = nil,
        padLayouts: PadLaunchLayouts? = nil,
        resuming: GameResuming? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        // Captured as a local: the closure outlives init and the remaining
        // stored properties are not initialized yet. The default writes
        // DuckStation's real per-game settings; tests inject their own.
        let gameDB = gameDB ?? DuckStationGameDB(candidates: DuckStationGameDB.standardCandidates(executable: config.executable))
        let configurator = gunConfigurator ?? DuckStationGunConfigWriter(fileSystem: fs, gunType: { serial in
            DuckStationGunType(supportedControllers: gameDB.controllers(serial: serial))
        }, pads: { game in
            padLayouts?.players(for: game, emulator: .duckStation, executable: config.executable) ?? []
        }, multitap: { game, players in
            padLayouts?.multitap(
                for: game, emulator: .duckStation, players: players,
                isSupported: game.serial.flatMap { gameDB.supportsMultitap(serial: $0) }
            ) ?? .usersOwn
        })
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "DuckStation",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + [game.mediaURL.path]
            },
            prepareForLaunch: { game, lightGuns in
                // DuckStation reads `<serial>.ini` from its gamesettings dir
                // on boot; the file must exist before the process spawns.
                configurator.prepareForLaunch(of: game, lightGuns: lightGuns)
            },
            resuming: resuming
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
        self.gameDB = gameDB
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let scanner = mediaScanner
        let reader = metadataReader
        let fs = fs
        let directories = mediaDirectories
        BackgroundDiskWork.run({
            Self.readDiscs(directories: directories, scanner: scanner, reader: reader, fs: fs)
        }, then: { [self] discs in
            completion(discs.map(makeGame))
        })
    }

    /// One disc image found on disk, with what could be read from the
    /// image itself. Built off the main actor: walking the media
    /// directories and opening each image costs disk (often network) I/O.
    private struct ScannedDisc: Sendable {
        let media: ScannedMedia
        /// From the image (ISO9660 SYSTEM.CNF) or the file name; nil when
        /// only the game database can resolve it.
        let serial: String?
        let title: String
    }

    private nonisolated static func readDiscs(
        directories: [MediaDirectoryConfig],
        scanner: MediaScanning,
        reader: DiscMetadataReading,
        fs: FileSystem
    ) -> [ScannedDisc] {
        let scanned = scanner.scan(
            directories: directories,
            extensions: discExtensions,
            label: "DuckStation",
            directoryKind: "media",
            subfolders: .oneLevel
        )
        return CueSheet.droppingTracks(scanned, fs: fs).map { media in
            ScannedDisc(
                media: media,
                serial: imageSerial(for: media, reader: reader),
                title: title(for: media, reader: reader)
            )
        }
    }

    private func makeGame(from disc: ScannedDisc) -> GameDefinition {
        let media = disc.media
        let title = disc.title
        // chd/pbp images carry no readable PVD here; DuckStation's own
        // gamedb.yaml knows every serial, matched by title plus the region
        // tag in the file name.
        let serial = disc.serial
            ?? gameDB.serial(title: DiscNaming.prettify(media.name), region: DiscNaming.region(in: media.name))
        let facts = gameDB.facts(serial: serial, title: title)
        return GameDefinition(
            shortName: media.name,
            title: title,
            year: facts.year,
            publisher: facts.publisher,
            systemKey: "\(id):\(Self.console.key)",
            systemTitle: Self.console.title,
            emulatorID: id,
            mediaURL: media.url,
            serial: serial,
            consoleKey: Self.console.key,
            consoleTitle: Self.console.title,
            // The resolved title, not the file name: a serial-named PBP
            // only carries its real name in the archive header.
            isLightGun: LightGunCatalog.isLightGun(consoleKey: Self.console.key, title: title),
            genre: facts.genre
        )
    }

    private nonisolated static func imageSerial(for media: ScannedMedia, reader: DiscMetadataReading) -> String? {
        switch media.url.pathExtension.lowercased() {
        case "iso", "img", "bin":
            if let serial = reader.serial(in: media.url) {
                return serial
            }
        default:
            break
        }
        return DiscSerial.fromFilename(media.name)
    }

    private nonisolated static func title(for media: ScannedMedia, reader: DiscMetadataReading) -> String {
        if media.url.pathExtension.lowercased() == "pbp",
           let pbpTitle = reader.pbpTitle(in: media.url) {
            return DiscNaming.prettify(pbpTitle)
        }
        return DiscNaming.prettify(media.name)
    }
}

extension EmulatorBackend {
    static let duckStation = EmulatorBackend(
        id: BackendID.duckStation,
        displayName: "DuckStation",
        makeProvider: { config, deps in
            DuckStationProvider(
                config: config,
                mediaScanner: deps.mediaScanner(for: BackendID.duckStation),
                padLayouts: deps.padLayouts,
                resuming: deps.resuming
            )
        }, consoles: [DuckStationProvider.console],
        imports: MediaImportRule(extensions: DuckStationProvider.discExtensions)
    )
}
