import Clocks
import Foundation

/// The long-lived objects behind the sources that keep a downloaded
/// database or an account. Built once per app run, so an index parsed or
/// a token fetched survives the agents being rebuilt for new settings.
struct MetadataSourceServices: Sendable {
    let gameTDB: GameTDBLookup
    let launchBox: LaunchBoxLookup
    let boxScans: BoxScanLookup
    let igdb: IGDBQuerying
    let credentials: CredentialStore
    /// The databases above that are kept in memory.
    let caches: [any MemoryCache]

    static func standard(
        cacheDirectory: URL,
        service: OmniEmuService?,
        credentials: CredentialStore,
        network: HTTPRequestSending & FileDownloading,
        extractor: ZipExtracting,
        fs: FileSystem,
        clock: DateClock
    ) -> MetadataSourceServices {
        let launchBox = LaunchBoxDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs, clock: clock)
        let gameTDB = GameTDBDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs, clock: clock)
        return MetadataSourceServices(
            gameTDB: gameTDB,
            launchBox: launchBox,
            boxScans: launchBox,
            igdb: service.map { IGDBProxyClient(service: $0, http: network) } ?? NoIGDBClient(),
            credentials: credentials,
            caches: [launchBox, gameTDB]
        )
    }

    /// No databases and no accounts: for listing the sources (their
    /// descriptors) and for tests.
    static let unavailable = MetadataSourceServices(
        gameTDB: NoGameTDBLookup(),
        launchBox: NoLaunchBoxLookup(),
        boxScans: NoLaunchBoxLookup(),
        igdb: NoIGDBClient(),
        credentials: NoCredentialStore(),
        caches: []
    )
}

struct NoLaunchBoxLookup: LaunchBoxLookup, BoxScanLookup {
    func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]> { .notFound }

    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata> {
        .failed("no LaunchBox database configured")
    }

    func pictures(consoleKey: String, titles: [String]) async -> AgentLookup<[LaunchBoxPicture]> { .notFound }
}

/// IGDB when the build names no OmniEmu service: the source is skipped.
struct NoIGDBClient: IGDBQuerying {
    var isAvailable: Bool { false }

    func game(titles: [String], platformID: Int) async -> AgentLookup<GameMetadata> {
        .failed(String(localized: "no OmniEmu service configured for IGDB"))
    }
}

struct NoCredentialStore: CredentialStore {
    func credentials(for agentID: String) -> AgentCredentials? { nil }
    func save(_ credentials: AgentCredentials, for agentID: String) throws {}
    func remove(for agentID: String) {}
}
