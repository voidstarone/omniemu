import Foundation

/// PCSX2 backend: scans directories for PlayStation 2 disc images, reads
/// each disc's serial for light-gun detection, and falls back to the
/// emulator's own GameIndex.yaml for titles when a file name carries no
/// readable name.
@MainActor
final class PCSX2Provider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `ConsoleCatalog.configuredConsoles` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "ps2", title: "PlayStation 2")

    let id = "pcsx2"
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let metadataReader: DiscMetadataReading
    private let gameIndex: GameIndexStore

    private static let discExtensions: Set<String> = ["iso", "chd", "cso", "img", "gz"]

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil,
        gameIndex: GameIndexStore? = nil
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "PCSX2",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + [game.mediaURL.path]
            }
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
        self.gameIndex = gameIndex ?? GameIndexStore(candidates: GameIndexStore.standardCandidates(executable: config.executable), fs: fs)
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        // Disc scan is cheap; keep it synchronous on the main actor for now.
        completion(buildGames())
    }

    private func buildGames() -> [GameDefinition] {
        mediaScanner.scan(
            directories: mediaDirectories,
            extensions: Self.discExtensions,
            label: "PCSX2",
            directoryKind: "media"
        ).map { media in
            let serial = serial(for: media)
            return GameDefinition(
                shortName: media.name,
                title: title(for: media, serial: serial),
                year: nil,
                publisher: nil,
                systemKey: "\(id):ps2",
                systemTitle: "PlayStation 2",
                emulatorID: id,
                mediaURL: media.url,
                serial: serial,
                consoleKey: Self.console.key,
                consoleTitle: Self.console.title,
                isLightGun: LightGunCatalog.isLightGun(consoleKey: "ps2", title: media.name)
            )
        }
    }

    private func serial(for media: ScannedMedia) -> String? {
        // chd/cso/gz have no plain ISO9660 layout; only the file name may
        // carry a serial.
        if ["iso", "img"].contains(media.url.pathExtension.lowercased()) {
            if let serial = metadataReader.serial(in: media.url) {
                return serial
            }
        }
        return DiscSerial.fromFilename(media.name)
    }

    private func title(for media: ScannedMedia, serial: String?) -> String {
        let prettified = DiscNaming.prettify(media.name)
        // When the file name is just a serial ("SLUS-20915.iso") the
        // emulator's GameIndex supplies the real title.
        if DiscSerial.fromAny(media.name) != nil, let serial, let title = gameIndex.title(for: serial) {
            return title
        }
        return prettified
    }
}

extension PCSX2Provider {
    /// Compatibility shim for older call sites; shared logic lives in
    /// `DiscNaming.prettify`.
    nonisolated static func prettify(_ raw: String) -> String {
        DiscNaming.prettify(raw)
    }
}
