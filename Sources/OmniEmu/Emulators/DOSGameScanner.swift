import Foundation

/// Finds zipped DOS games and unpacked game folders, whichever emulator runs
/// them. Each game is identified by `DOSGameMatcher` from its files and name
/// against libretro's DOS dat and the Total DOS Collection's fingerprints,
/// which gives it a title, year, publisher and genre; an unidentified game
/// keeps its file name as its title. Conclusions are cached per file, so an
/// unchanged archive is not read again.
struct DOSGameScannerImpl: ConsoleGameScanning {
    nonisolated static let console = ConsoleCatalog.Console(key: "dos", title: "MS-DOS")

    /// Archive formats that hold a game; also what can be dragged in.
    static let archiveExtensions: Set<String> = ["zip"]

    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    let fs: FileSystem
    let catalogs: DOSGameCatalogProviding
    let identifier: Identifier

    func games(
        in directories: [MediaDirectoryConfig], isWanted: @escaping @Sendable (ScannedMedia) -> Bool
    ) async -> [ConsoleGame] {
        let media = await BackgroundDiskWork.value { scan(directories, isWanted: isWanted) }
        // Nobody without DOS games needs the catalogs.
        guard !media.isEmpty else { return [] }
        // The cached catalogs only: a scan never waits on the network.
        let catalog = await catalogs.cachedCatalog()
        let identities = await BackgroundDiskWork.value { identifier.identify(media, catalog: catalog) }
        // Missing or stale catalogs are fetched for the next scan.
        let catalogs = catalogs
        Task.detached(priority: .utility) { await catalogs.refresh() }
        return zip(media, identities).map(Self.game)
    }

    private func scan(_ directories: [MediaDirectoryConfig], isWanted: (ScannedMedia) -> Bool) -> [ScannedMedia] {
        let archives = mediaScanner.scan(
            directories: directories,
            extensions: Self.archiveExtensions,
            label: label,
            directoryKind: "media",
            subfolders: .oneLevel
        )
        // Unpacked games are the folders directly in a media directory;
        // their own subfolders are game data, never further games.
        let folders = mediaScanner.scanFolders(
            directories: directories,
            label: label,
            // Asked first, as looking into folders takes long on a share.
            isGame: { folder in
                directories.contains { isWanted(ScannedMedia(directory: $0, url: folder)) }
                    && DOSGameTree.isGameFolder(folder, fs: fs)
            }
        )
        return (archives + folders).filter(isWanted)
    }

    private static func game(_ media: ScannedMedia, identity: DOSGameIdentity?) -> ConsoleGame {
        // libretro's name where it has one, which the title-keyed sources
        // (libretro thumbnails above all, whose images bear these names) find.
        let title = identity?.title ?? title(for: media.name)
        return ConsoleGame(
            media: media, title: title, serial: nil,
            // libretro names developers only; for DOS games they were most
            // often their own publishers too.
            facts: GameFacts(
                title: title, year: identity?.year, publisher: identity?.publisher, genre: identity?.genre,
                isLightGun: false
            )
        )
    }

    /// The file name as a title, without a "DOSBOX_" pack prefix
    /// ("DOSBOX_QUAKE" lists as "Quake"), so metadata matches the game.
    static func title(for name: String) -> String {
        let bare = name.replacingOccurrences(of: "^dosbox[ _-]+", with: "", options: [.regularExpression, .caseInsensitive])
        return DiscNaming.prettify(bare.isEmpty ? name : bare)
    }

    /// Identifies scanned games, reusing cached conclusions for files that
    /// have not changed.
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
}

extension DOSGameScannerImpl {
    /// The scanner over the standard catalogs and cache.
    @MainActor
    static func standard(label: String, mediaScanner: MediaScanning, deps: EmulatorProviderFactory.Dependencies) -> DOSGameScannerImpl {
        let host = deps.host
        return DOSGameScannerImpl(
            label: label, mediaScanner: mediaScanner, fs: host.files,
            catalogs: DOSGameCatalogStore.standard(
                cacheDirectory: deps.paths.cacheDirectory, http: host.network,
                downloader: host.network, extractor: host.zips, fs: host.files, now: host.clock.now
            ),
            identifier: Identifier(
                reader: host.gameFiles.dosEvidence, attributes: host.gameFiles.dosAttributes,
                cache: DOSIdentificationCacheImpl(cacheDirectory: deps.paths.cacheDirectory, fs: host.files)
            )
        )
    }
}
