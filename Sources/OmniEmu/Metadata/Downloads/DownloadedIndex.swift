import Foundation

/// A lookup table built from a downloaded database (GameTDB's PS3 list,
/// LaunchBox's games database), kept on disk so it is built once per
/// `maxAge`, not once per launch. A stale copy still answers while a
/// rebuild fails, and a failed rebuild is not retried for `retryDelay`,
/// so an offline Mac does not try again for every game.
actor DownloadedIndex<Index: Codable & Sendable> {
    /// How the cache file is written: JSON for small indexes, a binary
    /// property list for ones that carry large `Data` tables (JSON would
    /// spell them in base64, a third larger and slower to read).
    enum CacheFormat: Sendable {
        case json
        case binaryPropertyList
    }

    private struct CacheFile: Codable {
        let built: Date
        /// The `coverage` it was built with; nil in files without one.
        var coverage: String?
        let index: Index
    }

    private let label: String
    private let cacheFile: URL
    private let maxAge: TimeInterval
    /// Names what the build keeps of the database, when it keeps only a
    /// part. A copy built for another coverage counts as stale, so games
    /// a later version of the app adds are not missing until `maxAge`.
    private let coverage: String?
    private let retryDelay: TimeInterval
    private let format: CacheFormat
    private let fs: FileSystem
    private let now: @Sendable () -> Date
    private let build: @Sendable () async throws -> Index

    private var cached: CacheFile?
    private var readDisk = false
    private var lastFailure: Date?
    /// The build in progress, shared by every caller that asks meanwhile.
    private var building: Task<Index, Error>?

    init(
        label: String,
        cacheFile: URL,
        maxAge: TimeInterval,
        coverage: String? = nil,
        retryDelay: TimeInterval = 3600,
        format: CacheFormat = .json,
        fs: FileSystem,
        now: @escaping @Sendable () -> Date = Date.init,
        build: @escaping @Sendable () async throws -> Index
    ) {
        self.label = label
        self.cacheFile = cacheFile
        self.maxAge = maxAge
        self.coverage = coverage
        self.retryDelay = retryDelay
        self.format = format
        self.fs = fs
        self.now = now
        self.build = build
    }

    /// The index: from memory or disk while fresh, else rebuilt. Nil only
    /// when there is no copy at all and building failed.
    func index() async -> Index? {
        if !readDisk {
            readDisk = true
            cached = readCache()
        }
        if let cached, cached.coverage == coverage, now().timeIntervalSince(cached.built) < maxAge {
            return cached.index
        }
        if let lastFailure, now().timeIntervalSince(lastFailure) < retryDelay {
            return cached?.index
        }
        return await rebuild() ?? cached?.index
    }

    /// The copy in memory or on disk, however old, without building: for
    /// callers that must never wait on the network.
    func cachedIndex() -> Index? {
        if !readDisk {
            readDisk = true
            cached = readCache()
        }
        return cached?.index
    }

    private func rebuild() async -> Index? {
        let task = building ?? Task { try await build() }
        building = task
        defer { building = nil }
        do {
            let index = try await task.value
            let file = CacheFile(built: now(), coverage: coverage, index: index)
            cached = file
            lastFailure = nil
            writeCache(file)
            return index
        } catch {
            lastFailure = now()
            NSLog("Metadata: building the %@ index failed: %@", label, String(describing: error))
            return nil
        }
    }

    private func readCache() -> CacheFile? {
        guard let data = try? fs.readData(from: cacheFile) else { return nil }
        switch format {
        case .json: return try? JSONDecoder().decode(CacheFile.self, from: data)
        case .binaryPropertyList: return try? PropertyListDecoder().decode(CacheFile.self, from: data)
        }
    }

    private func writeCache(_ file: CacheFile) {
        guard let data = encoded(file) else { return }
        try? fs.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fs.writeData(data, to: cacheFile, options: .atomic)
    }

    private func encoded(_ file: CacheFile) -> Data? {
        switch format {
        case .json:
            return try? JSONEncoder().encode(file)
        case .binaryPropertyList:
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return try? encoder.encode(file)
        }
    }
}

extension DownloadedIndex: MemoryCache {
    /// Keeps an index that never made it to the disk: building it again
    /// means downloading it again.
    func emptyMemory() {
        guard building == nil, fs.fileExists(atPath: cacheFile.path) else { return }
        cached = nil
        readDisk = false
    }
}

/// Why a downloaded database could not be turned into an index.
enum DownloadedIndexError: LocalizedError, Equatable {
    case download(String)
    case extract(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .download(let reason), .extract(let reason), .parse(let reason): reason
        }
    }
}
