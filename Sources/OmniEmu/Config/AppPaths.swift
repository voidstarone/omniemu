import Foundation

/// Filesystem locations OmniEmu reads and writes. Persisted in `AppConfig` so
/// users can relocate the support and cache directories. Directories are
/// values rather than static singletons, keeping path policy out of the
/// components that use them.
struct AppPaths: Codable, Sendable, Equatable {
    /// Application Support root for durable user data (favorites, library
    /// cache, plugins, MAME hooker INIs). config.plist itself stays at the
    /// bootstrap location (`AppConfig.configDirectory`), because it is the
    /// file that names this directory.
    var supportDirectory: URL
    /// Cache root for regenerable data (MAME metadata).
    var cacheDirectory: URL

    /// Local artwork store where downloaded thumbnails land.
    var downloadedArtworkDirectory: URL {
        supportDirectory.appendingPathComponent("artwork", isDirectory: true)
    }

    /// Images the user chose for single games; they beat every other
    /// artwork source.
    var customArtworkDirectory: URL {
        supportDirectory.appendingPathComponent("artwork-custom", isDirectory: true)
    }

    /// Every other picture the user chose for single games, by slot.
    var mediaDirectory: URL {
        supportDirectory.appendingPathComponent("media", isDirectory: true)
    }

    /// What the info agents returned per game. Regenerable, so it lives
    /// with the caches.
    var fetchedMetadataFile: URL {
        cacheDirectory.appendingPathComponent("agent-metadata.json")
    }

    /// Pictures shown behind games in the Home view. Regenerable.
    var backdropDirectory: URL {
        cacheDirectory.appendingPathComponent("backdrops", isDirectory: true)
    }

    /// Backs and spines of game boxes. Regenerable.
    var boxScanDirectory: URL {
        cacheDirectory.appendingPathComponent("box-scans", isDirectory: true)
    }

    /// The game library repository: what the last scan found, so launch
    /// paints the library without walking any media directory.
    var libraryDatabase: URL {
        supportDirectory.appendingPathComponent("library.sqlite")
    }

    /// The JSON game list earlier versions kept; imported once into
    /// `libraryDatabase`, then removed.
    var legacyLibraryCache: URL {
        cacheDirectory.appendingPathComponent("library.json")
    }

    init(supportDirectory: URL, cacheDirectory: URL) {
        self.supportDirectory = supportDirectory
        self.cacheDirectory = cacheDirectory
    }

    /// Standard per-user locations: Application Support/OmniEmu and Caches/OmniEmu.
    static func standard(in folders: UserFolderLocating) -> AppPaths {
        AppPaths(
            supportDirectory: folders.applicationSupportDirectory.appendingPathComponent("OmniEmu", isDirectory: true),
            cacheDirectory: folders.cachesDirectory.appendingPathComponent("OmniEmu", isDirectory: true)
        )
    }

    /// Persisted as plain path strings so the plist stays hand-editable and
    /// self-repairing. Missing or unreadable values fall back to the
    /// `ConfigSurroundings` instead of failing the config decode.
    private enum CodingKeys: String, CodingKey {
        case supportDirectory
        case cacheDirectory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = try ConfigSurroundings.of(decoder).paths
        supportDirectory = Self.decodeURL(container, key: .supportDirectory, fallback: defaults.supportDirectory)
        cacheDirectory = Self.decodeURL(container, key: .cacheDirectory, fallback: defaults.cacheDirectory)
    }

    /// One decode attempt, one outcome: an absolute path (or a `file:` URL
    /// string, which older configs may hold) is used; an absent, undecodable,
    /// relative or non-file value falls back to the default, with the reason
    /// logged so a silently redirected location can be diagnosed.
    private static func decodeURL(_ container: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, fallback: URL) -> URL {
        let string: String
        do {
            guard let decoded = try container.decodeIfPresent(String.self, forKey: key) else { return fallback }
            string = decoded
        } catch {
            NSLog("AppPaths: cannot decode %@ (%@); using default", key.stringValue, error.localizedDescription)
            return fallback
        }
        if let url = absoluteFileURL(from: string) {
            return url
        }
        NSLog("AppPaths: %@ '%@' is not an absolute path; using default", key.stringValue, string)
        return fallback
    }

    /// Absolute paths only: a relative path would resolve against whatever
    /// the working directory happens to be.
    static func absoluteFileURL(from string: String) -> URL? {
        if string.hasPrefix("/") {
            return URL(fileURLWithPath: string)
        }
        if let url = URL(string: string), url.isFileURL, url.path.hasPrefix("/") {
            return URL(fileURLWithPath: url.path)
        }
        return nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(supportDirectory.path, forKey: .supportDirectory)
        try container.encode(cacheDirectory.path, forKey: .cacheDirectory)
    }
}
