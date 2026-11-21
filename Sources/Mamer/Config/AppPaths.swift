import Foundation

/// Filesystem locations Mamer reads and writes. Persisted in `AppConfig` so
/// users can relocate the support and cache directories. Directories are
/// values rather than static singletons, keeping path policy out of the
/// components that use them.
struct AppPaths: Codable, Sendable, Equatable {
    /// Application Support root for durable user data (config, favorites,
    /// library cache, plugins, MAME hooker INIs).
    var supportDirectory: URL
    /// Cache root for regenerable data (MAME metadata).
    var cacheDirectory: URL

    /// Local artwork store where downloaded thumbnails land.
    var downloadedArtworkDirectory: URL {
        supportDirectory.appendingPathComponent("artwork", isDirectory: true)
    }

    init(supportDirectory: URL, cacheDirectory: URL) {
        self.supportDirectory = supportDirectory
        self.cacheDirectory = cacheDirectory
    }

    /// Standard per-user locations: Application Support/Mamer and Caches/Mamer.
    static func defaultPaths() -> AppPaths {
        let baseSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let baseCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return AppPaths(
            supportDirectory: baseSupport.appendingPathComponent("Mamer", isDirectory: true),
            cacheDirectory: baseCache.appendingPathComponent("Mamer", isDirectory: true)
        )
    }
}
