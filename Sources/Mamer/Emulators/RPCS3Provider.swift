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

    let id = "rpcs3"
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
        completion(buildGames())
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

    private func buildGames() -> [GameDefinition] {
        var games: [GameDefinition] = []

        // Disc images (RPCS3 mounts .iso directly).
        for media in mediaScanner.scan(
            directories: mediaDirectories,
            extensions: ["iso"],
            label: "RPCS3",
            directoryKind: "media"
        ) {
            let serial = metadataReader.serial(in: media.url) ?? DiscSerial.fromFilename(media.name)
            games.append(GameDefinition(
                shortName: media.name,
                title: DiscNaming.prettify(media.name),
                year: nil,
                publisher: nil,
                systemKey: "\(id):ps3",
                systemTitle: "PlayStation 3",
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: "ps3", title: media.name)
            ))
        }

        // Game folders; the folder name is the serial.
        for media in mediaScanner.scanFolders(
            directories: mediaDirectories,
            label: "RPCS3",
            isGame: {
                folder in
                Self.isGameFolder(folder, fs: fs)
            }
        ) {
            let serial = DiscSerial.fromBare(media.name)
            let sfo = sfoData(in: media.url)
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
                systemKey: "\(id):ps3",
                systemTitle: "PlayStation 3",
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: "ps3", title: title)
            ))
        }

        return games
    }

    private func sfoData(in gameFolder: URL) -> ParamSFOData? {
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
