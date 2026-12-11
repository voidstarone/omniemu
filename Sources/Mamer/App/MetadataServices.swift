import Foundation

/// What the Get Info panel can do to one game's artwork and metadata.
@MainActor
protocol GameMetadataEditing: AnyObject {
    /// Enabled artwork agents that cover the game, highest priority first.
    func artworkSources(for game: GameDefinition) -> [AgentDescriptor]
    /// What the info agents know about the game.
    func fetchedInfo(for game: GameDefinition) -> GameMetadata
    /// Every image the sources have for the game, as they are found.
    func artworkOptions(for game: GameDefinition) -> AsyncStream<ArtworkOption>
    func hasCustomArtwork(for game: GameDefinition) -> Bool
    /// Makes the image the game's artwork, ahead of every source.
    func setCustomArtwork(_ image: Data, for game: GameDefinition) throws
    /// Likewise, from an image file.
    func setCustomArtwork(from file: URL, for game: GameDefinition) throws
    func removeCustomArtwork(for game: GameDefinition)
    /// Asks the agents again, honouring the game's current overrides.
    func refreshMetadata(for game: GameDefinition)
    /// Searches the sources' catalogs by name for an entry to match the
    /// game to; each source's answer arrives as it finishes.
    func searchMatches(_ text: String, for game: GameDefinition) -> AsyncStream<MatchSearchBatch>
}

/// Composition root of the metadata system: the artwork loader the grids
/// share, the prioritized agents and the fetchers that run them. The
/// loader is fixed at launch (grid controllers hold it); the agents and
/// fetchers are rebuilt when Preferences change their inputs.
@MainActor
final class MetadataServices: GameMetadataEditing {
    let loader: ArtworkImageLoader
    /// Sign-in for the sources that need an account.
    let accounts: MetadataAccounts

    private let sources: MetadataSourceServices
    private let infoOverrides: GameInfoOverridesStore
    private let fetchedMetadata: FetchedMetadataStore
    private let http: HTTPClient
    private let fs: FileSystem
    private let changes: ArtworkChangeBroadcaster
    private var lookup: Lookup
    /// Told which games wait for and go through metadata work, for the
    /// library's progress display.
    private let progress: (any MetadataWorkReporting)?
    /// Games already reported as queued for auto-matching with this
    /// lookup; its matcher searches each game once.
    private var autoMatchReported: Set<String> = []

    /// Everything built from one config.
    private struct Lookup {
        let artworkAgents: [ArtworkAgent]
        let resolver: ArtworkResolver
        let artworkFetcher: ArtworkFetcher
        let infoFetcher: GameInfoFetcher
        let customArtwork: ArtworkFileStore
        let gallery: ArtworkGallery
        let matchSearch: MatchSearchCatalog
        let autoMatcher: AutoMatcher
    }

    init(
        config: AppConfig,
        infoOverrides: GameInfoOverridesStore,
        fetchedMetadata: FetchedMetadataStore,
        http: HTTPClient? = nil,
        sources: MetadataSourceServices? = nil,
        fs: FileSystem = DefaultFileSystem(),
        progress: (any MetadataWorkReporting)? = nil
    ) {
        // The web, plus the games' own files for the agents that read them.
        let http = http ?? LocalMediaHTTPClient(fs: fs)
        self.infoOverrides = infoOverrides
        self.fetchedMetadata = fetchedMetadata
        self.http = http
        self.fs = fs
        self.progress = progress
        let sources = sources ?? .standard(cacheDirectory: config.paths.cacheDirectory, fs: fs)
        self.sources = sources
        accounts = MetadataAccountsImpl(
            agents: MetadataAgentCatalog.standard(sources: sources).accountAgents,
            store: sources.credentials
        )
        let resolver = Self.makeResolver(config, fs: fs)
        let loader = ArtworkImageLoader(resolver: resolver)
        self.loader = loader
        changes = ArtworkChangeBroadcaster(loader: loader, launchResolver: resolver)
        lookup = Self.makeLookup(
            config,
            resolver: resolver,
            http: http,
            sources: sources,
            fs: fs,
            changes: changes,
            fetchedMetadata: fetchedMetadata,
            progress: progress
        )
    }

    /// Rebuilds agents and fetchers for new folders, paths, thumbnail
    /// systems or agent priority. Existing grid controllers keep the
    /// launch-time loader.
    func rebuildLookup(for config: AppConfig) {
        lookup = Self.makeLookup(
            config,
            resolver: Self.makeResolver(config, fs: fs),
            http: http,
            sources: sources,
            fs: fs,
            changes: changes,
            fetchedMetadata: fetchedMetadata,
            progress: progress
        )
        autoMatchReported = []
    }

    /// Starts background downloads of missing artwork and metadata, then
    /// matches the games nobody has matched yet (see `autoMatch`).
    /// `retryingFailures` also asks again about games the sources had
    /// nothing for (or failed on) earlier this session.
    func fetchMissing(for games: [GameDefinition], retryingFailures: Bool = false) {
        let artworkRequests = games.map(artworkRequest)
        let infoRequests = games.filter { !$0.isBios }.map(infoRequest)
        let unmatched = games.filter { !$0.isBios && infoOverrides.overrides(for: $0.id).matchName == nil }
        let lookup = lookup
        let matching = Set(unmatched.map(\.id).filter { autoMatchReported.insert($0).inserted })
        let progress = progress
        Task {
            if retryingFailures {
                await lookup.artworkFetcher.forgetFailures()
                await lookup.infoFetcher.forgetAsked()
            }
            // Only the games with work left are passed on, so each queued
            // game is reported finished by the stage that took it.
            let artwork = await lookup.artworkFetcher.needingDownload(artworkRequests)
            let info = await lookup.infoFetcher.needingLookup(infoRequests)
            progress?.queue(artwork.map(\.game.id), for: .artwork)
            progress?.queue(info.map(\.game.id), for: .info)
            progress?.queue(unmatched.map(\.id).filter(matching.contains), for: .matching)
            await lookup.artworkFetcher.fetchMissing(for: artwork)
            await lookup.infoFetcher.fetchMissing(for: info)
            await autoMatch(unmatched, reporting: matching, using: lookup)
        }
    }

    /// Library > Fetch Metadata: asks again about the games still missing
    /// a match or an image (`MetadataFetchScope`), including the ones the
    /// sources had nothing for earlier. Complete games are left alone.
    func fetchIncomplete(for games: [GameDefinition]) {
        let resolver = lookup.resolver
        let incomplete = MetadataFetchScope.incomplete(
            games,
            isMatched: { [infoOverrides] game in
                MetadataFetchScope.hasExactKey(game) || infoOverrides.overrides(for: game.id).matchName != nil
            },
            hasImage: { game in resolver.url(emulatorID: game.emulatorID, shortName: game.shortName) != nil }
        )
        fetchMissing(for: incomplete, retryingFailures: true)
    }

    /// Library > Fetch All Metadata (Shift): asks every source again about
    /// every game, replacing downloaded artwork and details, then matches
    /// the games still unmatched. Custom artwork and Get Info choices stay.
    func fetchAll(for games: [GameDefinition]) {
        let targets = games.filter { !$0.isBios }
        let artwork = targets.map(artworkRequest)
        let info = targets.map { game -> InfoRequest in
            var request = infoRequest(for: game)
            request.answeredAgentIDs = []
            return request
        }
        let unmatched = targets.filter { infoOverrides.overrides(for: $0.id).matchName == nil }
        let matching = Set(unmatched.map(\.id).filter { autoMatchReported.insert($0).inserted })
        let ids = targets.map(\.id)
        progress?.queue(ids, for: .artwork)
        progress?.queue(ids, for: .info)
        progress?.queue(unmatched.map(\.id).filter(matching.contains), for: .matching)
        let lookup = lookup
        Task {
            await lookup.artworkFetcher.forgetFailures()
            await lookup.infoFetcher.forgetAsked()
            await lookup.artworkFetcher.refresh(artwork, reportsProgress: true)
            await lookup.infoFetcher.refresh(info, reportsProgress: true)
            await autoMatch(unmatched, reporting: matching, using: lookup)
        }
    }

    /// Matches each game to its best guess that has an image
    /// (`AutoMatcher`), as Find Match would, then fetches its artwork
    /// again so the match's highest-priority image (box art first, see
    /// `ArtworkKind.matchedPriority`) replaces the downloaded one. Games
    /// the user matched meanwhile are left alone.
    /// `reporting` are the games queued with `progress` for matching;
    /// a match queues their artwork and info refresh before the matching
    /// finishes, so the tile goes on waiting rather than flashing ready.
    private func autoMatch(_ games: [GameDefinition], reporting: Set<String> = [], using lookup: Lookup) async {
        var matched: [String: GameInfoOverrides] = [:]
        var matchedGames: [GameDefinition] = []
        for game in games {
            let reports = reporting.contains(game.id)
            if reports { progress?.begin(game.id, stage: .matching) }
            defer { if reports { progress?.finish(game.id, stage: .matching) } }
            guard let candidate = await lookup.autoMatcher.match(game) else { continue }
            let current = infoOverrides.overrides(for: game.id)
            guard current.matchName == nil else { continue }
            matched[game.id] = AutoMatchPolicy.applying(candidate, to: current)
            matchedGames.append(game)
            if reports {
                progress?.queue([game.id], for: .artwork)
                progress?.queue([game.id], for: .info)
            }
        }
        guard !matched.isEmpty else { return }
        NSLog("Metadata: matched %d games automatically", matched.count)
        infoOverrides.setAll(matched)
        for game in matchedGames {
            refresh(game, reportsProgress: reporting.contains(game.id))
        }
    }

    // MARK: - GameMetadataEditing

    func artworkSources(for game: GameDefinition) -> [AgentDescriptor] {
        lookup.artworkAgents.filter { $0.supports(game) }.map(\.descriptor)
    }

    func fetchedInfo(for game: GameDefinition) -> GameMetadata {
        fetchedMetadata.metadata(for: game.id)
    }

    func hasCustomArtwork(for game: GameDefinition) -> Bool {
        !lookup.customArtwork.existing(emulatorID: game.emulatorID, shortName: game.shortName).isEmpty
    }

    func artworkOptions(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        lookup.gallery.options(for: artworkRequest(for: game))
    }

    func setCustomArtwork(from file: URL, for game: GameDefinition) throws {
        let data = try fs.readData(from: file)
        guard ImageFormat.detect(data) != nil else {
            throw CustomArtworkError.notAnImage(file.lastPathComponent)
        }
        try setCustomArtwork(data, for: game)
    }

    func setCustomArtwork(_ image: Data, for game: GameDefinition) throws {
        try lookup.customArtwork.write(image, emulatorID: game.emulatorID, shortName: game.shortName)
        artworkChanged(for: game)
    }

    func removeCustomArtwork(for game: GameDefinition) {
        lookup.customArtwork.remove(emulatorID: game.emulatorID, shortName: game.shortName)
        artworkChanged(for: game)
    }

    func searchMatches(_ text: String, for game: GameDefinition) -> AsyncStream<MatchSearchBatch> {
        lookup.matchSearch.search(text, for: game)
    }

    func refreshMetadata(for game: GameDefinition) {
        refresh(game, reportsProgress: false)
    }

    /// `reportsProgress` for a refresh already queued with `progress`.
    private func refresh(_ game: GameDefinition, reportsProgress: Bool) {
        let artwork = artworkRequest(for: game)
        var info = infoRequest(for: game)
        info.answeredAgentIDs = []
        let lookup = lookup
        Task {
            await lookup.artworkFetcher.refresh(artwork, reportsProgress: reportsProgress)
            await lookup.infoFetcher.refresh(info, reportsProgress: reportsProgress)
        }
    }

    // MARK: - Building blocks

    private func artworkRequest(for game: GameDefinition) -> ArtworkRequest {
        ArtworkRequest(game: game, overrides: infoOverrides.overrides(for: game.id))
    }

    private func infoRequest(for game: GameDefinition) -> InfoRequest {
        InfoRequest(
            game: game,
            matchName: infoOverrides.overrides(for: game.id).matchName,
            answeredAgentIDs: fetchedMetadata.answeredAgentIDs(for: game.id)
        )
    }

    private func artworkChanged(for game: GameDefinition) {
        lookup.resolver.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
        changes.artworkChanged(emulatorID: game.emulatorID, shortName: game.shortName)
    }

    private static func makeResolver(_ config: AppConfig, fs: FileSystem) -> ArtworkResolver {
        ArtworkResolver(artworkDirectories: AppConfigChanges.artworkDirectories(config), paths: config.paths, fs: fs)
    }

    private static func makeLookup(
        _ config: AppConfig,
        resolver: ArtworkResolver,
        http: HTTPClient,
        sources: MetadataSourceServices,
        fs: FileSystem,
        changes: ArtworkChangeBroadcaster,
        fetchedMetadata: FetchedMetadataStore,
        progress: (any MetadataWorkReporting)?
    ) -> Lookup {
        let catalog = MetadataAgentCatalog.standard(thumbnailSystems: config.thumbnailSystems, http: http, sources: sources)
        let settings = config.metadataAgents
        fetchedMetadata.setAgentPriority(catalog.enabledIDs(settings))
        let artworkAgents = catalog.artworkAgents(settings)
        let matchSearch = MatchSearchCatalog.standard(config: config, http: http, fs: fs)
        return Lookup(
            artworkAgents: artworkAgents,
            resolver: resolver,
            artworkFetcher: ArtworkFetcher(
                agents: artworkAgents,
                http: http,
                resolver: resolver,
                paths: config.paths,
                fs: fs,
                onSaved: { emulatorID, shortName in
                    await changes.artworkChanged(emulatorID: emulatorID, shortName: shortName)
                },
                progress: progress
            ),
            infoFetcher: GameInfoFetcher(
                agents: catalog.infoAgents(settings),
                deliver: { records in await fetchedMetadata.record(records) },
                progress: progress
            ),
            customArtwork: ArtworkFileStore(directory: config.paths.customArtworkDirectory, fs: fs),
            gallery: ArtworkGallery(agents: artworkAgents, http: http, includedArt: catalog.includedArtworkAgents),
            matchSearch: matchSearch,
            autoMatcher: AutoMatcher(
                catalog: matchSearch,
                checker: MatchImageCheckerImpl(agents: artworkAgents, http: http)
            )
        )
    }
}

enum CustomArtworkError: LocalizedError {
    case notAnImage(String)

    var errorDescription: String? {
        switch self {
        case .notAnImage(let name):
            return "\(name) is not a PNG or JPEG image."
        }
    }
}

/// Tells the launch-time artwork objects and the grids that one game's
/// artwork changed on disk: cached lookups and decoded images are dropped
/// before the notification makes the grids reload the cell.
@MainActor
final class ArtworkChangeBroadcaster {
    private let loader: ArtworkImageLoader
    private let launchResolver: ArtworkResolver

    init(loader: ArtworkImageLoader, launchResolver: ArtworkResolver) {
        self.loader = loader
        self.launchResolver = launchResolver
    }

    func artworkChanged(emulatorID: String, shortName: String) {
        launchResolver.invalidate(emulatorID: emulatorID, shortName: shortName)
        loader.forget(gameID: "\(emulatorID):\(shortName)")
        NotificationCenter.default.post(
            name: .artworkDownloaded,
            object: nil,
            userInfo: ["emulator": emulatorID, "name": shortName]
        )
    }
}
