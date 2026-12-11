import Foundation

/// The long-lived objects behind the sources that keep a downloaded
/// database or an account. Built once per app run, so an index parsed or
/// a token fetched survives the agents being rebuilt for new settings.
struct MetadataSourceServices: Sendable {
    let gameTDB: GameTDBLookup
    let launchBox: LaunchBoxLookup
    let igdb: IGDBQuerying
    let credentials: CredentialStore

    static func standard(
        cacheDirectory: URL,
        service: MamerService? = MamerService.fromBundle(),
        credentials: CredentialStore = KeychainCredentialStoreImpl(),
        fs: FileSystem = DefaultFileSystem()
    ) -> MetadataSourceServices {
        let network = URLSessionHTTPClientImpl()
        let extractor = UnzipExtractorImpl()
        return MetadataSourceServices(
            gameTDB: GameTDBDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs),
            launchBox: LaunchBoxDatabase(cacheDirectory: cacheDirectory, downloader: network, extractor: extractor, fs: fs),
            igdb: service.map { IGDBProxyClient(service: $0, http: network) } ?? NoIGDBClient(),
            credentials: credentials
        )
    }

    /// No databases and no accounts: for listing the sources (their
    /// descriptors) and for tests.
    static let unavailable = MetadataSourceServices(
        gameTDB: NoGameTDBLookup(),
        launchBox: NoLaunchBoxLookup(),
        igdb: NoIGDBClient(),
        credentials: NoCredentialStore()
    )
}

struct NoLaunchBoxLookup: LaunchBoxLookup {
    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata> {
        .failed("no LaunchBox database configured")
    }
}

/// IGDB when the build names no Mamer service: the source is skipped.
struct NoIGDBClient: IGDBQuerying {
    var isAvailable: Bool { false }

    func game(titles: [String], platformID: Int) async -> AgentLookup<GameMetadata> {
        .failed("no Mamer service configured for IGDB")
    }
}

struct NoCredentialStore: CredentialStore {
    func credentials(for agentID: String) -> AgentCredentials? { nil }
    func save(_ credentials: AgentCredentials, for agentID: String) throws {}
    func remove(for agentID: String) {}
}
