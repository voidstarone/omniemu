import Foundation

/// Composition root of the metadata system.
@MainActor
struct MetadataServicesFactory {
    let infoOverrides: GameInfoOverridesStore
    let fetchedMetadata: FetchedMetadataStore
    let http: HTTPClient
    let sources: MetadataSourceServices
    let fs: FileSystem
    let notifications: NotificationCenter
    let makeMatchSearch: (AppConfig) -> MatchSearchCatalog
    /// Told which games wait for and go through metadata work.
    let progress: (any MetadataWorkReporting)?

    func make(config: AppConfig) -> MetadataServices {
        let accounts = MetadataAccountsImpl(
            agents: MetadataAgentCatalog.standard(http: http, sources: sources).accountAgents,
            store: sources.credentials
        )
        let resolver = makeResolver(config)
        let loader = ArtworkImageLoader(resolver: resolver)
        let changes = ArtworkChangeBroadcaster(loader: loader, notifications: notifications)
        return MetadataServices(
            accounts: accounts,
            loader: loader,
            changes: changes,
            lookup: makeLookup(config, resolver: resolver, changes: changes),
            infoOverrides: infoOverrides,
            fetchedMetadata: fetchedMetadata,
            fs: fs,
            progress: progress,
            makeResolver: makeResolver,
            makeLookup: { makeLookup($0, resolver: $1, changes: changes) }
        )
    }

    private func makeResolver(_ config: AppConfig) -> ArtworkResolver {
        ArtworkResolver(artworkDirectories: AppConfigChanges.artworkDirectories(config), paths: config.paths, fs: fs)
    }

    private func makeLookup(
        _ config: AppConfig, resolver: ArtworkResolver, changes: ArtworkChangeBroadcaster
    ) -> MetadataServices.Lookup {
        let matchSearch = makeMatchSearch(config)
        let catalog = MetadataAgentCatalog.standard(thumbnailSystems: config.thumbnailSystems, http: http, sources: sources)
        let settings = config.metadataAgents
        fetchedMetadata.setAgentPriority(catalog.enabledIDs(settings))
        let artworkAgents = catalog.artworkAgents(settings)
        let launchBox = catalog.infoAgents(settings).first { $0.id == LaunchBoxAgent.agentID }
        return MetadataServices.Lookup(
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
            media: GameMediaStore(
                covers: ArtworkFileStore(directory: config.paths.customArtworkDirectory, fs: fs),
                directory: config.paths.mediaDirectory, fs: fs
            ),
            downloadedArtwork: ArtworkFileStore(directory: config.paths.downloadedArtworkDirectory, fs: fs),
            gallery: ArtworkGallery(agents: artworkAgents, http: http, includedArt: catalog.includedArtworkAgents),
            boxScans: BoxScanFinder(
                lookup: sources.boxScans,
                store: BoxScanStore(directory: config.paths.boxScanDirectory, http: http, fs: fs),
                covers: { launchBox?.supports($0) == true }
            ),
            matchSearch: matchSearch,
            autoMatcher: AutoMatcher(
                catalog: matchSearch,
                checker: MatchImageCheckerImpl(agents: artworkAgents, http: http)
            )
        )
    }
}
