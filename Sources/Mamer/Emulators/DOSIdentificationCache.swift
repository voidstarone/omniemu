import Foundation

/// What the matcher concluded for each DOS game file, kept between scans
/// so an unchanged archive on a network share is not read again. An entry
/// holds while the file's size and date and the catalog's stamp do.
protocol DOSIdentificationCaching: Sendable {
    func load() -> [String: DOSIdentificationCacheEntry]
    func save(_ entries: [String: DOSIdentificationCacheEntry])
}

struct DOSIdentificationCacheEntry: Codable, Equatable, Sendable {
    let attributes: DOSFileAttributes
    /// `DOSGameCatalog.stamp` of the catalog that matched it.
    let catalogStamp: String
    let identity: DOSGameIdentity?

    func holds(for attributes: DOSFileAttributes, catalogStamp: String) -> Bool {
        self.attributes == attributes && self.catalogStamp == catalogStamp
    }
}

struct DOSIdentificationCacheImpl: DOSIdentificationCaching {
    let file: URL
    let fs: FileSystem

    init(cacheDirectory: URL, fs: FileSystem = DefaultFileSystem()) {
        file = cacheDirectory.appendingPathComponent("dos-identifications.v1.json")
        self.fs = fs
    }

    func load() -> [String: DOSIdentificationCacheEntry] {
        guard let data = try? fs.readData(from: file),
              let entries = try? JSONDecoder().decode([String: DOSIdentificationCacheEntry].self, from: data) else { return [:] }
        return entries
    }

    func save(_ entries: [String: DOSIdentificationCacheEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fs.writeData(data, to: file, options: .atomic)
    }
}
