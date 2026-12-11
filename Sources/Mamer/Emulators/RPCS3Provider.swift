import Foundation

/// RPCS3 backend: scans directories for PS3 game folders (the folder name
/// is the disc serial) and disc images. Titles come from each game's
/// PARAM.SFO; the serial is always available from the folder name.
@MainActor
final class RPCS3Provider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `ConsoleCatalog.configuredConsoles` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "ps3", title: "PlayStation 3")

    let id = BackendID.rpcs3
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let metadataReader: DiscMetadataReading
    private let fs: FileSystem

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "RPCS3",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + [game.mediaURL.path]
            }
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let source = Source(id: id, directories: mediaDirectories, scanner: mediaScanner, reader: metadataReader, fs: fs)
        // Every step here is disk (often network) I/O: run it off the main
        // actor so the UI stays responsive while the folders are walked.
        BackgroundDiskWork.run({ Self.buildGames(from: source) }, then: completion)
    }

    /// What a scan reads from; captured on the main actor, used off it.
    private struct Source: Sendable {
        let id: String
        let directories: [MediaDirectoryConfig]
        let scanner: MediaScanning
        let reader: DiscMetadataReading
        let fs: FileSystem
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
        let id = source.id
        let fs = source.fs
        var games: [GameDefinition] = []

        // Disc images (RPCS3 mounts .iso directly).
        for media in source.scanner.scan(
            directories: source.directories,
            extensions: ["iso"],
            label: "RPCS3",
            directoryKind: "media"
        ) {
            let serial = source.reader.serial(in: media.url) ?? DiscSerial.fromFilename(media.name)
            games.append(GameDefinition(
                shortName: media.name,
                title: DiscNaming.prettify(media.name),
                year: nil,
                publisher: nil,
                systemKey: "\(id):\(Self.console.key)",
                systemTitle: Self.console.title,
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: Self.console.key, title: media.name)
            ))
        }

        // Game folders; the folder name is the serial.
        for media in source.scanner.scanFolders(
            directories: source.directories,
            label: "RPCS3",
            isGame: { isGameFolder($0, fs: fs) }
        ) {
            let serial = DiscSerial.fromBare(media.name)
            let sfo = sfoData(in: media.url, fs: fs)
            let title: String
            if let sfoTitle = sfo?.title, !sfoTitle.isEmpty {
                title = DiscNaming.prettify(sfoTitle)
            } else {
                title = serial ?? DiscNaming.prettify(media.name)
            }
            games.append(GameDefinition(
                shortName: media.name,
                title: title,
                year: nil,
                publisher: nil,
                systemKey: "\(id):\(Self.console.key)",
                systemTitle: Self.console.title,
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: Self.console.key, title: title)
            ))
        }

        return games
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
