import Clocks
import Foundation

/// Hands out the `DOSGameCatalog` built from libretro's dat and the Total
/// DOS Collection's fingerprints, rebuilding it only when either index
/// changed: joining them costs a few hundred milliseconds.
protocol DOSGameCatalogProviding: Sendable {
    /// From the cached indexes only: for scans, which never wait on the
    /// network.
    func cachedCatalog() async -> DOSGameCatalog
    /// Downloading missing or stale indexes first: for Find Match.
    func catalog() async -> DOSGameCatalog
    /// Brings both indexes up to date for later scans.
    func refresh() async
}

actor DOSGameCatalogStore: DOSGameCatalogProviding {
    private let libretro: DOSGameDatabase
    private let fingerprints: DOSFingerprintDatabase
    private var built: DOSGameCatalog?

    init(libretro: DOSGameDatabase, fingerprints: DOSFingerprintDatabase) {
        self.libretro = libretro
        self.fingerprints = fingerprints
    }

    func cachedCatalog() async -> DOSGameCatalog {
        catalog(libretro: await libretro.cachedIndex(), fingerprints: await fingerprints.cachedIndex())
    }

    func catalog() async -> DOSGameCatalog {
        async let dat = libretro.index()
        async let collection = fingerprints.index()
        return catalog(libretro: await dat, fingerprints: await collection)
    }

    func refresh() async {
        await libretro.refresh()
        await fingerprints.refresh()
    }

    private func catalog(libretro: DOSGameIndex?, fingerprints: DOSFingerprintIndex?) -> DOSGameCatalog {
        if let built, built.stamp == DOSGameCatalog.stamp(libretro: libretro, fingerprints: fingerprints) {
            return built
        }
        let catalog = DOSGameCatalog(libretro: libretro, fingerprints: fingerprints)
        built = catalog
        return catalog
    }
}

extension DOSGameCatalogStore {
    /// The store over the standard downloads in `cacheDirectory`.
    static func standard(
        cacheDirectory: URL,
        http: HTTPClient,
        downloader: FileDownloading,
        extractor: ZipExtracting,
        fs: FileSystem & FilePartReading,
        clock: DateClock
    ) -> DOSGameCatalogStore {
        DOSGameCatalogStore(
            libretro: DOSGameDatabaseImpl(cacheDirectory: cacheDirectory, http: http, fs: fs, clock: clock),
            fingerprints: DOSFingerprintDatabaseImpl(
                cacheDirectory: cacheDirectory,
                downloader: downloader,
                extractor: extractor,
                fs: fs,
                clock: clock
            )
        )
    }
}
