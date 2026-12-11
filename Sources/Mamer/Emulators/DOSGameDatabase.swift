import Foundation

/// libretro's DOS dat, kept in the cache directory. Scans read the cached
/// copy only, so listing games never waits on the network; `refresh`
/// downloads a new copy in the background for the next scan.
protocol DOSGameDatabase: Sendable {
    /// The cached dat, or nil before it was ever downloaded.
    func cachedIndex() async -> DOSGameIndex?
    /// The dat, downloading it when the cache is missing or stale.
    func index() async -> DOSGameIndex?
}

extension DOSGameDatabase {
    /// Brings the cache up to date for later scans.
    func refresh() async {
        _ = await index()
    }
}

struct DOSGameDatabaseImpl: DOSGameDatabase {
    static let url = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/dat/DOS.dat")!
    /// libretro updates the dat every few weeks.
    static let maxAge: TimeInterval = 14 * 24 * 3600

    private let downloaded: DownloadedIndex<DOSGameIndex>

    init(
        cacheDirectory: URL,
        http: HTTPClient,
        fs: FileSystem = DefaultFileSystem(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        downloaded = DownloadedIndex(
            label: "libretro DOS",
            // Versioned: bump when DOSGameIndex's shape changes.
            cacheFile: cacheDirectory.appendingPathComponent("libretro-dos-dat.v1.json"),
            maxAge: Self.maxAge,
            fs: fs,
            now: now,
            build: { try await Self.download(http: http) }
        )
    }

    func cachedIndex() async -> DOSGameIndex? {
        await downloaded.cachedIndex()
    }

    func index() async -> DOSGameIndex? {
        await downloaded.index()
    }

    private static func download(http: HTTPClient) async throws -> DOSGameIndex {
        switch await http.get(url) {
        case .ok(let data):
            guard let text = String(data: data, encoding: .utf8) else {
                throw DownloadedIndexError.parse("DOS.dat is not UTF-8")
            }
            let index = DOSDatParser.parse(text)
            guard !index.isEmpty else { throw DownloadedIndexError.parse("DOS.dat lists no games") }
            return index
        case .status(let code):
            throw DownloadedIndexError.download("HTTP \(code)")
        case .failed(let message):
            throw DownloadedIndexError.download(message)
        }
    }
}
