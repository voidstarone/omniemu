import Foundation

/// PCSX2 backend: scans directories for PlayStation 2 disc images, reads
/// each disc's serial for light-gun detection, and falls back to the
/// emulator's own GameIndex.yaml for titles when a file name carries no
/// readable name.
@MainActor
final class PCSX2Provider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "ps2", title: "PlayStation 2")

    let id = BackendID.pcsx2
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let metadataReader: DiscMetadataReading
    private let gameIndex: GameIndexStore

    private let fs: FileSystem

    /// Every disc image format PCSX2 opens (its own file dialog list);
    /// cue/bin pairs list once, as the cue.
    nonisolated static let discExtensions: Set<String> = ["iso", "chd", "cso", "zso", "img", "gz", "cue", "bin", "mdf"]

    /// The pads found while preparing a launch, for the arguments and
    /// environment built right after.
    private final class LaunchPads {
        var order = PCSX2PadOrder(players: [])
        var multitap = MultitapState.usersOwn
    }

    init(
        config: EmulatorConfig,
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        metadataReader: DiscMetadataReading? = nil,
        gameIndex: GameIndexStore? = nil,
        gunConfigWriter: PCSX2GunConfigWriter = PCSX2GunConfigWriter(),
        controllerDBWriter: PCSX2ControllerDBWriter? = nil,
        padConfigWriter: PCSX2PadConfigWriter = PCSX2PadConfigWriter(),
        padLayouts: PadLaunchLayouts? = nil,
        resuming: GameResuming? = nil
    ) {
        let controllerDBWriter = controllerDBWriter ?? PCSX2ControllerDBWriter(
            bundledDatabaseURL: PCSX2ControllerDBWriter.bundledDatabaseURL(executable: config.executable)
        )
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        let launchPads = LaunchPads()
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "PCSX2",
            buildArguments: { game, lightGuns in
                config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + padConfigWriter.installForLaunch(
                        serial: game.serial,
                        players: launchPads.order.players,
                        multitap: launchPads.multitap
                    )
                    + [Self.launchImage(for: game.mediaURL, fs: fs).path]
            },
            buildEnvironment: { _, _ in
                PCSX2GunConfigWriter.launchEnvironment(base: ProcessInfo.processInfo.environment)
                    .merging(launchPads.order.hints) { _, hint in hint }
            },
            prepareForLaunch: { game, _ in
                let players = padLayouts?.players(for: game, emulator: .pcsx2, executable: config.executable) ?? []
                launchPads.multitap = padLayouts?.multitap(for: game, emulator: .pcsx2, players: players) ?? .usersOwn
                launchPads.order = PCSX2PadOrder(players: PCSX2Wheel.players(players, for: game))
                // PCSX2 reads its USB ports and controller DB at startup;
                // both must be current before spawn.
                gunConfigWriter.install()
                controllerDBWriter.install()
            },
            resuming: resuming
        )
        // Also at startup, so PCSX2 opened by hand finds the guns too.
        gunConfigWriter.install()
        controllerDBWriter.install()
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
        self.metadataReader = metadataReader ?? DiscMetadataReader()
        self.gameIndex = gameIndex ?? GameIndexStore(candidates: GameIndexStore.standardCandidates(executable: config.executable), fs: fs)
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

    /// One disc image found on disk, with the serial read from it. Built
    /// off the main actor: walking the media directories and opening each
    /// image costs disk (often network) I/O per game.
    private struct ScannedDisc: Sendable {
        let media: ScannedMedia
        let serial: String?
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
            label: "PCSX2",
            directoryKind: "media",
            subfolders: .oneLevel
        )
        return CueSheet.droppingTracks(scanned, fs: fs).map { media in
            ScannedDisc(media: media, serial: serial(for: media, reader: reader, fs: fs))
        }
    }

    private func makeGame(from disc: ScannedDisc) -> GameDefinition {
        let media = disc.media
        // Resolved before the catalog lookup: a serial-named image only
        // gets its real title (and light-gun match) from the game index.
        let title = title(for: media, serial: disc.serial)
        // chd/cso images carry no readable filesystem here; PCSX2's own
        // GameIndex knows every serial, matched by title plus the region
        // tag in the file name. The serial keys cover art lookups.
        let serial = disc.serial
            ?? gameIndex.serial(title: title, region: DiscNaming.region(in: media.name))
        return GameDefinition(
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
        )
    }

    /// The file PCSX2 is asked to boot. Its disc loader has no cue
    /// parser (a .cue fails "Unable to identify the ISO image type"), but
    /// it boots the raw data track directly, so a cue resolves to its
    /// first FILE. PS2 discs keep the game data on track 1.
    nonisolated static func launchImage(for media: URL, fs: FileSystem) -> URL {
        guard media.pathExtension.lowercased() == "cue" else { return media }
        return CueSheet.trackURLs(of: media, fs: fs).first ?? media
    }

    private nonisolated static func serial(for media: ScannedMedia, reader: DiscMetadataReading, fs: FileSystem) -> String? {
        // chd/cso/gz have no plain ISO9660 layout; only the file name may
        // carry a serial. A cue's serial lives in its first (data) track.
        let ext = media.url.pathExtension.lowercased()
        let image = ext == "cue" ? CueSheet.trackURLs(of: media.url, fs: fs).first : media.url
        if let image, ["iso", "img", "bin"].contains(image.pathExtension.lowercased()) {
            if let serial = reader.serial(in: image) {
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

extension EmulatorBackend {
    static let pcsx2 = EmulatorBackend(
        id: BackendID.pcsx2,
        displayName: "PCSX2",
        makeProvider: { config, deps in
            PCSX2Provider(
                config: config,
                mediaScanner: deps.mediaScanner(for: BackendID.pcsx2),
                padLayouts: deps.padLayouts,
                resuming: deps.resuming
            )
        }, consoles: [PCSX2Provider.console],
        imports: MediaImportRule(extensions: PCSX2Provider.discExtensions)
    )
}
