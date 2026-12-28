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

    static func standard(
        cacheDirectory: URL,
        service: MamerService?,
        credentials: CredentialStore,
        network: HTTPRequestSending & FileDownloading,
        extractor: ZipExtracting,
        fs: FileSystem
    ) -> MetadataSourceServices {
        let launchBox = LaunchBoxDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs)
        return MetadataSourceServices(
            gameTDB: GameTDBDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs),
            launchBox: launchBox,
            boxScans: launchBox,
            igdb: service.map { IGDBProxyClient(service: $0, http: network) } ?? NoIGDBClient(),
            credentials: credentials
        )
    }

    /// No databases and no accounts: for listing the sources (their
    /// descriptors) and for tests.
    static let unavailable = MetadataSourceServices(
        gameTDB: NoGameTDBLookup(),
        launchBox: NoLaunchBoxLookup(),
        boxScans: NoLaunchBoxLookup(),
        igdb: NoIGDBClient(),
        credentials: NoCredentialStore()
    )
}

struct NoLaunchBoxLookup: LaunchBoxLookup, BoxScanLookup {
    func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]> { .notFound }

    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata> {
        .failed("no LaunchBox database configured")
    }
}

/// IGDB when the build names no Mamer service: the source is skipped.
struct NoIGDBClient: IGDBQuerying {
    var isAvailable: Bool { false }

    func game(titles: [String], platformID: Int) async -> AgentLookup<GameMetadata> {
        .failed(String(localized: "no Mamer service configured for IGDB"))
    }
}

struct NoCredentialStore: CredentialStore {
    func credentials(for agentID: String) -> AgentCredentials? { nil }
    func save(_ credentials: AgentCredentials, for agentID: String) throws {}
    func remove(for agentID: String) {}
}
