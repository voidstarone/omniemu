import Foundation

/// DOSBox Staging backend: lists zipped DOS games and unpacked game
/// folders. A zip unpacks on its first launch into a writable drive
/// (`DOSGameWorkspace`); the program to run is chosen from the drive's
/// files at each launch (`DOSProgramPicker`), so a game installed by its
/// own installer on the first launch runs directly on the next. Each game
/// is identified by `DOSGameMatcher` from its files and name against
/// libretro's DOS dat and the Total DOS Collection's fingerprints, which
/// gives it a title, year, publisher and genre; an unidentified game
/// keeps its file name as its title. Conclusions are cached per file, so
/// an unchanged archive is not read again.
@MainActor
final class DOSBoxStagingProvider: EmulatorProvider {
    /// The console this backend produces; the filter sidebar and
    /// `EmulatorBackend` read it, so the title lives here
    /// alone.
    nonisolated static let console = ConsoleCatalog.Console(key: "dos", title: "MS-DOS")

    /// Archive formats this backend lists; also what can be dragged in.
    nonisolated static let archiveExtensions: Set<String> = ["zip"]

    let id = BackendID.dosboxStaging
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let fs: FileSystem
    private let catalogs: DOSGameCatalogProviding
    private let evidenceReader: DOSGameEvidenceReading
    private let attributes: DOSFileAttributesReading
    private let identificationCache: DOSIdentificationCaching

    init(
        config: EmulatorConfig,
        workspace: DOSGameWorkspace,
        catalogs: DOSGameCatalogProviding,
        identificationCache: DOSIdentificationCaching,
        fs: FileSystem,
        mediaScanner: MediaScanning,
        attributes: DOSFileAttributesReading,
        evidenceReader: DOSGameEvidenceReading,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String]
    ) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.fs = fs
        self.catalogs = catalogs
        self.identificationCache = identificationCache
        self.attributes = attributes
        self.evidenceReader = evidenceReader
        self.launcher = ProcessGameLauncher(
            executable: config.executable,
            label: "DOSBox Staging",
            buildArguments: { game, lightGuns in
                let driveRoot = workspace.driveRoot(for: game.mediaURL)
                let plan = DOSProgramPicker.plan(
                    for: DOSGameTree.listing(of: driveRoot, fs: fs),
                    gameName: game.shortName
                )
                return config.extraArgs
                    + (lightGuns ? config.lightgunExtraArgs : [])
                    + DOSBoxCommandLine.arguments(driveRoot: driveRoot, plan: plan)
            },
            prepareForLaunch: { game, _ in
                // The program is chosen from the unpacked files, so the
                // drive must exist before the arguments are built.
                workspace.prepare(game.mediaURL)
            },
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
        self.mediaScanner = mediaScanner
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let scanner = mediaScanner
        let fs = fs
        let directories = mediaDirectories
        let id = id
        let identifier = Identifier(reader: evidenceReader, attributes: attributes, cache: identificationCache)
        let catalogs = catalogs
        Task {
            // The cached catalogs only: a scan never waits on the network.
            let catalog = await catalogs.cachedCatalog()
            BackgroundDiskWork.run({
                let media = Self.scan(directories: directories, scanner: scanner, fs: fs)
                let identities = identifier.identify(media, catalog: catalog)
                return zip(media, identities).map { Self.game(id: id, media: $0, identity: $1) }
            }, then: completion)
            // Missing or stale catalogs are fetched for the next scan.
            Task.detached(priority: .utility) { await catalogs.refresh() }
        }
    }

    /// Identifies scanned games off the main actor, reusing cached
    /// conclusions for files that have not changed.
    struct Identifier: Sendable {
        let reader: DOSGameEvidenceReading
        let attributes: DOSFileAttributesReading
        let cache: DOSIdentificationCaching

        func identify(_ media: [ScannedMedia], catalog: DOSGameCatalog) -> [DOSGameIdentity?] {
            guard !catalog.isEmpty else { return media.map { _ in nil } }
            let stamp = catalog.stamp
            let cached = cache.load()
            var entries: [String: DOSIdentificationCacheEntry] = [:]
            let identities = media.map { item -> DOSGameIdentity? in
                let key = item.url.standardizedFileURL.path
                let fileAttributes = attributes.attributes(of: item.url)
                if let fileAttributes, let entry = cached[key], entry.holds(for: fileAttributes, catalogStamp: stamp) {
                    entries[key] = entry
                    return entry.identity
                }
                let identity = reader.evidence(for: item.url, name: item.name)
                    .flatMap { DOSGameMatcher.match($0, catalog: catalog).identified }
                if let fileAttributes {
                    entries[key] = DOSIdentificationCacheEntry(attributes: fileAttributes, catalogStamp: stamp, identity: identity)
                }
                return identity
            }
            // Entries of files no longer listed are dropped.
            if entries != cached { cache.save(entries) }
            return identities
        }
    }

    /// Walking the media directories costs disk (often network) I/O, so
    /// it runs off the main actor.
    private nonisolated static func scan(
        directories: [MediaDirectoryConfig],
        scanner: MediaScanning,
        fs: FileSystem
    ) -> [ScannedMedia] {
        let archives = scanner.scan(
            directories: directories,
            extensions: archiveExtensions,
            label: "DOSBox Staging",
            directoryKind: "media",
            subfolders: .oneLevel
        )
        // Unpacked games are the folders directly in a media directory;
        // their own subfolders are game data, never further games.
        let folders = scanner.scanFolders(
            directories: directories,
            label: "DOSBox Staging",
            isGame: { DOSGameTree.isGameFolder($0, fs: fs) }
        )
        return archives + folders
    }

    /// The file name as a title, without a "DOSBOX_" pack prefix
    /// ("DOSBOX_QUAKE" lists as "Quake"), so metadata matches the game.
    nonisolated static func title(for name: String) -> String {
        let bare = name.replacingOccurrences(of: "^dosbox[ _-]+", with: "", options: [.regularExpression, .caseInsensitive])
        return DiscNaming.prettify(bare.isEmpty ? name : bare)
    }

    private nonisolated static func game(id: String, media: ScannedMedia, identity: DOSGameIdentity?) -> GameDefinition {
        GameDefinition(
            shortName: media.name,
            // libretro's name where it has one, which the title-keyed
            // sources (libretro thumbnails above all, whose images bear
            // these names) find.
            title: identity?.title ?? title(for: media.name),
            year: identity?.year,
            // libretro names developers only; for DOS games they were most
            // often their own publishers too.
            publisher: identity?.publisher,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: media.url,
            serial: nil,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: false,
            genre: identity?.genre
        )
    }
}

extension EmulatorBackend {
    static let dosboxStaging = EmulatorBackend(
        id: BackendID.dosboxStaging,
        displayName: "DOSBox Staging",
        makeProvider: { config, deps in
            let host = deps.host
            return DOSBoxStagingProvider(
                config: config,
                workspace: DOSGameWorkspaceImpl(
                    directory: DOSGameWorkspaceImpl.defaultDirectory(paths: deps.paths),
                    fs: host.files,
                    extractor: DittoArchiveExtractor(files: host.files)
                ),
                catalogs: DOSGameCatalogStore.standard(
                    cacheDirectory: deps.paths.cacheDirectory, http: host.network,
                    downloader: host.network, extractor: host.zips, fs: host.files
                ),
                identificationCache: DOSIdentificationCacheImpl(cacheDirectory: deps.paths.cacheDirectory, fs: host.files),
                fs: host.files,
                mediaScanner: deps.mediaScanner(for: BackendID.dosboxStaging),
                attributes: host.gameFiles.dosAttributes,
                evidenceReader: host.gameFiles.dosEvidence,
                processLauncher: deps.host.makeProcessLauncher(),
                inheritedEnvironment: deps.host.environment
            )
        }, consoles: [DOSBoxStagingProvider.console],
        imports: MediaImportRule(extensions: DOSBoxStagingProvider.archiveExtensions, folders: true),
        matchSource: { _, means in
            DOSDatMatchSource(
                catalogs: DOSGameCatalogStore.standard(
                    cacheDirectory: means.cacheDirectory, http: means.http,
                    downloader: means.downloader, extractor: means.extractor, fs: means.fs
                ),
                evidenceReader: means.dosEvidence,
                artworkAgentID: means.thumbnailsAgentID
            )
        },
        // No settings file lists game folders; the user adds them.
        detection: .app(
            "DOSBox Staging.app", binaries: ["dosbox"], developerDirectory: "dosbox-staging",
            extraArgs: ["--fullscreen"]
        )
    )
}

private extension DOSGameCatalogStore {
    /// The store over the standard downloads in `cacheDirectory`.
    static func standard(
        cacheDirectory: URL,
        http: HTTPClient,
        downloader: FileDownloading,
        extractor: ZipExtracting,
        fs: FileSystem
    ) -> DOSGameCatalogStore {
        DOSGameCatalogStore(
            libretro: DOSGameDatabaseImpl(cacheDirectory: cacheDirectory, http: http, fs: fs),
            fingerprints: DOSFingerprintDatabaseImpl(
                cacheDirectory: cacheDirectory,
                downloader: downloader,
                extractor: extractor,
                fs: fs
            )
        )
    }
}
