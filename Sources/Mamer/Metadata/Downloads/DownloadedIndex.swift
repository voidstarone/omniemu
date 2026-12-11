import Foundation

/// A lookup table built from a downloaded database (GameTDB's PS3 list,
/// LaunchBox's games database), kept on disk so it is built once per
/// `maxAge`, not once per launch. A stale copy still answers while a
/// rebuild fails, and a failed rebuild is not retried for `retryDelay`,
/// so an offline Mac does not try again for every game.
actor DownloadedIndex<Index: Codable & Sendable> {
    private struct CacheFile: Codable {
        let built: Date
        let index: Index
    }

    private let label: String
    private let cacheFile: URL
    private let maxAge: TimeInterval
    private let retryDelay: TimeInterval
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
        retryDelay: TimeInterval = 3600,
        fs: FileSystem = DefaultFileSystem(),
        now: @escaping @Sendable () -> Date = Date.init,
        build: @escaping @Sendable () async throws -> Index
    ) {
        self.label = label
        self.cacheFile = cacheFile
        self.maxAge = maxAge
        self.retryDelay = retryDelay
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
        if let cached, now().timeIntervalSince(cached.built) < maxAge {
            return cached.index
        }
        if let lastFailure, now().timeIntervalSince(lastFailure) < retryDelay {
            return cached?.index
        }
        return await rebuild() ?? cached?.index
    }

    private func rebuild() async -> Index? {
        let task = building ?? Task { try await build() }
        building = task
        defer { building = nil }
        do {
            let index = try await task.value
            let file = CacheFile(built: now(), index: index)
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
        return try? JSONDecoder().decode(CacheFile.self, from: data)
    }

    private func writeCache(_ file: CacheFile) {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? fs.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fs.writeData(data, to: cacheFile, options: .atomic)
    }
}

/// Why a downloaded database could not be turned into an index.
enum DownloadedIndexError: Error, Equatable {
    case download(String)
    case extract(String)
    case parse(String)
}
