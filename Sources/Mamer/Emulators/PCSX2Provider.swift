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

    private let fs: FileSystem

    /// Every disc image format PCSX2 opens (its own file dialog list);
    /// cue/bin pairs list once, as the cue.
    private static let discExtensions: Set<String> = ["iso", "chd", "cso", "zso", "img", "gz", "cue", "bin", "mdf"]

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil,
        gameIndex: GameIndexStore? = nil,
        gunConfigWriter: PCSX2GunConfigWriter = PCSX2GunConfigWriter(),
        controllerDBWriter: PCSX2ControllerDBWriter? = nil
    ) {
        let controllerDBWriter = controllerDBWriter ?? PCSX2ControllerDBWriter(
            bundledDatabaseURL: PCSX2ControllerDBWriter.bundledDatabaseURL(executable: config.executable)
        )
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "PCSX2",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + [Self.launchImage(for: game.mediaURL, fs: fs).path]
            },
            buildEnvironment: { _, lightGuns in
                PCSX2GunConfigWriter.launchEnvironment(
                    lightGuns: lightGuns,
                    base: ProcessInfo.processInfo.environment
                )
            },
            prepareForLaunch: { _, _ in
                // PCSX2 reads its USB ports and controller DB at startup;
                // both must be current before spawn.
                gunConfigWriter.install()
                controllerDBWriter.install()
            }
        )
        // Also at startup, so PCSX2 opened by hand finds the guns too.
        gunConfigWriter.install()
        controllerDBWriter.install()
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
        self.gameIndex = gameIndex ?? GameIndexStore(candidates: GameIndexStore.standardCandidates(executable: config.executable), fs: fs)
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        // Disc scan is cheap; keep it synchronous on the main actor for now.
        completion(buildGames())
    }

    private func buildGames() -> [GameDefinition] {
        let scanned = mediaScanner.scan(
            directories: mediaDirectories,
            extensions: Self.discExtensions,
            label: "PCSX2",
            directoryKind: "media",
            includeSubfolders: true
        )
        return CueSheet.droppingTracks(scanned, fs: fs).map { media in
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

    /// The file PCSX2 is asked to boot. Its disc loader has no cue
    /// parser (a .cue fails "Unable to identify the ISO image type"), but
    /// it boots the raw data track directly, so a cue resolves to its
    /// first FILE. PS2 discs keep the game data on track 1.
    nonisolated static func launchImage(for media: URL, fs: FileSystem) -> URL {
        guard media.pathExtension.lowercased() == "cue" else { return media }
        return CueSheet.trackURLs(of: media, fs: fs).first ?? media
    }

    private func serial(for media: ScannedMedia) -> String? {
        // chd/cso/gz have no plain ISO9660 layout; only the file name may
        // carry a serial. A cue's serial lives in its first (data) track.
        let ext = media.url.pathExtension.lowercased()
        let image = ext == "cue" ? CueSheet.trackURLs(of: media.url, fs: fs).first : media.url
        if let image, ["iso", "img", "bin"].contains(image.pathExtension.lowercased()) {
            if let serial = metadataReader.serial(in: image) {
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
