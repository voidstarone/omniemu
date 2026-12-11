import Foundation

/// Persists the game library between launches: the provider output (plus
/// favorite flags) of the last finished scan. Launch paints from it
/// without walking any media directory; only a rescan touches the disks.
@MainActor
protocol LibraryRepository: AnyObject {
    /// The stored entries in the order they were saved, or nil when no
    /// scan was ever stored (as opposed to a scan that found no games).
    func load() -> [GameDefinition]?
    /// Replaces the stored library with `entries` as one unit. A failure
    /// is logged; the in-memory library stays authoritative.
    func replaceAll(with entries: [GameDefinition])
}

/// One-time move of the JSON game list earlier versions kept into the
/// current repository, so upgrading does not cost a full rescan.
@MainActor
enum LibraryRepositoryMigration {
    static func importLegacy(from legacy: JSONLibraryRepository, into repository: LibraryRepository, fs: FileSystem) {
        guard repository.load() == nil, let entries = legacy.load() else { return }
        repository.replaceAll(with: entries)
        guard repository.load() != nil else { return }
        try? fs.removeItem(at: legacy.fileURL)
        NSLog("GameLibrary: imported %d games from %@", entries.count, legacy.fileURL.path)
    }
}
