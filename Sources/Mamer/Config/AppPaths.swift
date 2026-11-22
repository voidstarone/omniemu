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

    /// Persisted as plain path strings so the plist stays hand-editable and
    /// self-repairing. Missing or unreadable values fall back to the
    /// standard per-user locations instead of failing the config decode.
    private enum CodingKeys: String, CodingKey {
        case supportDirectory
        case cacheDirectory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.defaultPaths()
        supportDirectory = Self.decodeURL(container, key: .supportDirectory, fallback: defaults.supportDirectory)
        cacheDirectory = Self.decodeURL(container, key: .cacheDirectory, fallback: defaults.cacheDirectory)
    }

    private static func decodeURL(_ container: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, fallback: URL) -> URL {
        let decoded: String?? = try? container.decodeIfPresent(String.self, forKey: key)
        guard let string = decoded ?? nil else { return fallback }
        // URL(string:) accepts plain paths and returns a scheme-less URL
        // that Foundation cannot read or write; only use it for real URLs.
        if string.hasPrefix("/") {
            return URL(fileURLWithPath: string)
        }
        return URL(string: string) ?? URL(fileURLWithPath: string)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(supportDirectory.path, forKey: .supportDirectory)
        try container.encode(cacheDirectory.path, forKey: .cacheDirectory)
    }
}
