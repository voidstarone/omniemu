import Foundation

/// DuckStation backend: scans directories for PlayStation disc images.
/// CUE/BIN pairs list once (the cue wins); serials come from the disc
/// image where readable, and PBP archives contribute their embedded title.
@MainActor
final class DuckStationProvider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `ConsoleCatalog.configuredConsoles` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "psx", title: "PlayStation")

    let id = "duckstation"
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let metadataReader: DiscMetadataReading
    private let gameDB: DuckStationGameDB
    private let gunConfigWriter = DuckStationGunConfigWriter()
    private let fs: FileSystem

    private static let discExtensions: Set<String> = ["cue", "chd", "pbp", "iso", "img", "bin"]

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil,
        gameDB: DuckStationGameDB? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        // Captured as a local: the closure outlives init and the remaining
        // stored properties are not initialized yet.
        let writer = gunConfigWriter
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
                writer.write(for: game, lightGuns: lightGuns)
            }
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
        self.gameDB = gameDB ?? DuckStationGameDB(candidates: DuckStationGameDB.standardCandidates(executable: config.executable))
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        completion(buildGames())
    }

    private func buildGames() -> [GameDefinition] {
        var scanned = mediaScanner.scan(
            directories: mediaDirectories,
            extensions: Self.discExtensions,
            label: "DuckStation",
            directoryKind: "media",
            includeSubfolders: true
        )
        scanned = CueSheet.droppingTracks(scanned, fs: fs)

        return scanned.map { media in
            let serial = serial(for: media)
            let title = title(for: media)
            return GameDefinition(
                shortName: media.name,
                title: title,
                year: nil,
                publisher: nil,
                systemKey: "\(id):psx",
                systemTitle: "PlayStation",
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: "psx", title: media.name),
                genre: gameDB.genre(serial: serial, title: title)
            )
        }
    }

    private func serial(for media: ScannedMedia) -> String? {
        switch media.url.pathExtension.lowercased() {
        case "iso", "img", "bin":
            if let serial = metadataReader.serial(in: media.url) {
                return serial
            }
        default:
            break
        }
        if let serial = DiscSerial.fromFilename(media.name) {
            return serial
        }
        // chd/pbp images carry no readable PVD here; DuckStation's own
        // gamedb.yaml knows every serial, matched by title plus the region
        // tag in the file name.
        return gameDB.serial(title: DiscNaming.prettify(media.name), region: DiscNaming.region(in: media.name))
    }

    private func title(for media: ScannedMedia) -> String {
        if media.url.pathExtension.lowercased() == "pbp",
           let pbpTitle = metadataReader.pbpTitle(in: media.url) {
            return DiscNaming.prettify(pbpTitle)
        }
        return DiscNaming.prettify(media.name)
    }
}
