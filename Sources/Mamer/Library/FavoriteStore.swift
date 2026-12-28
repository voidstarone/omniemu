import Foundation

/// Persists the set of favorited game ids as JSON in Application Support.
@MainActor
final class FavoriteStore {
    private let file: JSONFileStore<[String]>
    private(set) var names: Set<String>
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths, fileURL: URL? = nil, fs: FileSystem) {
        let file = JSONFileStore<[String]>(
            fileURL: fileURL ?? paths.supportDirectory.appendingPathComponent("favorites.json"),
            fs: fs,
            label: "FavoriteStore"
        )
        self.file = file
        // Stored as a sorted, de-duplicated list of normalised ids; an
        // older file that differs is rewritten once.
        let stored = file.load { Array(Set($0.map(Self.normalized))).sorted() }
        names = Set(stored ?? [])
    }

    /// Migrates ids recorded before duplicate-suffix stripping
    /// ("mame:hotd(1)" -> "mame:hotd") so favorites survive the rename.
    nonisolated static func normalized(_ id: String) -> String {
        GameDefinition.duplicateStripped(id) ?? id
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }

    func removeObserver(_ token: UUID) {
        observers.remove(token)
    }

    private func notifyObservers() {
        observers.notify(())
    }

    func toggle(_ name: String) {
        if names.contains(name) {
            names.remove(name)
        } else {
            names.insert(name)
        }
        persist()
        notifyObservers()
    }

    private func persist() {
        file.save(names.sorted())
    }
}

extension FavoriteStore: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        var changed = names
        for move in moves where changed.remove(move.from.id) != nil {
            changed.insert(move.to.id)
        }
        guard changed != names else { return }
        names = changed
        persist()
        notifyObservers()
    }
}
