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

/// The metadata system: the artwork loader the grids
/// share, the prioritized agents and the fetchers that run them, as
/// `MetadataServicesFactory` builds them. All but
/// the loader, which the grids hold, are rebuilt when Preferences change
/// their inputs; the loader follows to the new folders.
@MainActor
final class MetadataServices: GameMetadataEditing {
    let loader: ArtworkImageLoader
    /// Sign-in for the sources that need an account.
    let accounts: MetadataAccounts

    private let infoOverrides: GameInfoOverridesStore
    private let fetchedMetadata: FetchedMetadataStore
    private let fs: FileSystem
    private let changes: ArtworkChangeBroadcaster
    private let makeResolver: (AppConfig) -> ArtworkResolver
    private let makeLookup: (AppConfig, ArtworkResolver) -> Lookup
    private var lookup: Lookup
    /// Told which games wait for and go through metadata work, for the
    /// library's progress display.
    private let progress: (any MetadataWorkReporting)?
    /// Games already reported as queued for auto-matching with this
    /// lookup; its matcher searches each game once.
    private var autoMatchReported: Set<String> = []

    /// Everything built from one config.
    struct Lookup {
        let artworkAgents: [ArtworkAgent]
        let resolver: ArtworkResolver
        let artworkFetcher: ArtworkFetcher
        let infoFetcher: GameInfoFetcher
        let customArtwork: ArtworkFileStore
        let downloadedArtwork: ArtworkFileStore
        let gallery: ArtworkGallery
        let boxScans: BoxScanFinder
        let matchSearch: MatchSearchCatalog
        let autoMatcher: AutoMatcher
    }

    init(
        accounts: MetadataAccounts,
        loader: ArtworkImageLoader,
        changes: ArtworkChangeBroadcaster,
        lookup: Lookup,
        infoOverrides: GameInfoOverridesStore,
        fetchedMetadata: FetchedMetadataStore,
        fs: FileSystem,
        progress: (any MetadataWorkReporting)?,
        makeResolver: @escaping (AppConfig) -> ArtworkResolver,
        makeLookup: @escaping (AppConfig, ArtworkResolver) -> Lookup
    ) {
        self.accounts = accounts
        self.loader = loader
        self.changes = changes
        self.lookup = lookup
        self.infoOverrides = infoOverrides
        self.fetchedMetadata = fetchedMetadata
        self.fs = fs
        self.progress = progress
        self.makeResolver = makeResolver
        self.makeLookup = makeLookup
    }

    /// Rebuilds agents and fetchers for new folders, paths, thumbnail
    /// systems or agent priority.
    func rebuildLookup(for config: AppConfig) {
        let resolver = makeResolver(config)
        // Before the agents: their new priority makes the screens look again.
        loader.use(resolver)
        lookup = makeLookup(config, resolver)
        autoMatchReported = []
    }

    /// Starts background downloads of missing artwork and metadata, then
    /// matches the games nobody has matched yet (see `autoMatch`).
    /// `retryingFailures` also asks again about games the sources had
    /// nothing for (or failed on) earlier. `detailsOnly` are games to ask
    /// the info sources about without touching their artwork or match.
    func fetchMissing(
        for games: [GameDefinition],
        detailsOnly: [GameDefinition] = [],
        retryingFailures: Bool = false
    ) {
        let artworkRequests = games.map(artworkRequest)
        let infoRequests = (games + detailsOnly).filter { !$0.isBios }.map { game in
            infoRequest(for: game, retryingNotFound: retryingFailures)
        }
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
    /// sources had nothing for earlier. Complete games are left alone,
    /// except that the info sources are asked for a missing player count.
    func fetchIncomplete(for games: [GameDefinition]) {
        let resolver = lookup.resolver
        let incomplete = MetadataFetchScope.incomplete(
            games,
            isMatched: { [infoOverrides] game in
                MetadataFetchScope.hasExactKey(game) || infoOverrides.overrides(for: game.id).matchName != nil
            },
            hasImage: { game in resolver.url(emulatorID: game.emulatorID, shortName: game.shortName) != nil }
        )
        let incompleteIDs = Set(incomplete.map(\.id))
        let uncounted = MetadataFetchScope.missingPlayerCount(games).filter { !incompleteIDs.contains($0.id) }
        fetchMissing(for: incomplete, detailsOnly: uncounted, retryingFailures: true)
    }

    /// Library > Fetch All Metadata (Shift), or Fetch Metadata for the
    /// selected game: asks every source again about every one of `games`, replacing downloaded artwork and details, then matches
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
        let matching = Set(unmatched.map(\.id))
        autoMatchReported.formUnion(matching)
        let ids = targets.map(\.id)
        progress?.queue(ids, for: .artwork)
        progress?.queue(ids, for: .info)
        progress?.queue(unmatched.map(\.id).filter(matching.contains), for: .matching)
        let lookup = lookup
        Task {
            await lookup.artworkFetcher.forgetFailures()
            await lookup.infoFetcher.forgetAsked()
            await lookup.autoMatcher.forget(matching)
            await lookup.artworkFetcher.refresh(artwork, reportsProgress: true)
            await lookup.infoFetcher.refresh(info, reportsProgress: true)
            await autoMatch(unmatched, reporting: matching, using: lookup)
        }
    }

    /// Matches each game to its best guess that has an image
    /// (`AutoMatcher`), as Find Match would, then fetches its artwork
    /// again so the match's highest-priority image (box art first, see
    /// `ArtworkKind.downloadPriority`) replaces the downloaded one. Games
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

    /// `retryingNotFound` asks sources that did not know the game again:
    /// their databases grow, and so does what the app reads from them.
    private func infoRequest(for game: GameDefinition, retryingNotFound: Bool = false) -> InfoRequest {
        InfoRequest(
            game: game,
            matchName: infoOverrides.overrides(for: game.id).matchName,
            answeredAgentIDs: retryingNotFound
                ? fetchedMetadata.foundAgentIDs(for: game.id)
                : fetchedMetadata.answeredAgentIDs(for: game.id)
        )
    }

    private func artworkChanged(for game: GameDefinition) {
        lookup.resolver.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
        changes.artworkChanged(emulatorID: game.emulatorID, shortName: game.shortName)
    }
}

extension MetadataServices: GamePictureFinding {
    func screens(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        lookup.gallery.options(for: artworkRequest(for: game), kinds: [.background, .snap, .title])
    }
}

extension MetadataServices: BoxScanFinding {
    func boxScans(for game: GameDefinition) async -> BoxScans? {
        await lookup.boxScans.scans(for: AgentQuery(game: game, matchName: infoOverrides.overrides(for: game.id).matchName))
    }
}

extension MetadataServices: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        for move in moves {
            let moved = [lookup.customArtwork, lookup.downloadedArtwork].map { $0.carry(move) }
            guard moved.contains(true) else { continue }
            lookup.resolver.invalidate(emulatorID: move.to.emulatorID, shortName: move.to.shortName)
            changes.artworkChanged(emulatorID: move.to.emulatorID, shortName: move.to.shortName)
        }
    }
}

enum CustomArtworkError: LocalizedError {
    case notAnImage(String)

    var errorDescription: String? {
        switch self {
        case .notAnImage(let name):
            return String(localized: "\(name) is not a PNG or JPEG image.")
        }
    }
}

/// Tells the artwork loader and the grids that one game's
/// artwork changed on disk: cached lookups and decoded images are dropped
/// before the notification makes the grids reload the cell.
@MainActor
final class ArtworkChangeBroadcaster {
    private let loader: ArtworkImageLoader
    private let notifications: NotificationCenter

    init(loader: ArtworkImageLoader, notifications: NotificationCenter) {
        self.notifications = notifications
        self.loader = loader
    }

    func artworkChanged(emulatorID: String, shortName: String) {
        loader.artworkChanged(emulatorID: emulatorID, shortName: shortName)
        notifications.post(
            name: .artworkDownloaded,
            object: nil,
            userInfo: ["emulator": emulatorID, "name": shortName]
        )
    }
}
