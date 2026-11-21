import Foundation

/// Persists the set of favorited game ids as JSON in Application Support.
@MainActor
final class FavoriteStore {
    private let fileURL: URL
    private let fs: FileSystem
    private(set) var names: Set<String>
    private var observers: [UUID: () -> Void] = [:]

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        self.fileURL = fileURL ?? paths.supportDirectory.appendingPathComponent("favorites.json")
        self.fs = fs
        self.names = []
        guard fs.fileExists(atPath: self.fileURL.path) else { return }
        do {
            let data = try fs.readData(from: self.fileURL)
            do {
                let decoded = try JSONDecoder().decode([String].self, from: data)
                let raw = Set(decoded)
                let normalized = Set(decoded.map(Self.normalized))
                self.names = normalized
                if normalized != raw {
                    persist()
                }
            } catch {
                NSLog("FavoriteStore favorites decode failed: %@", error.localizedDescription)
                quarantineCorruptFile(data: data)
            }
        } catch {
            NSLog("FavoriteStore favorites read failed: %@", error.localizedDescription)
            quarantineCorruptFile(data: nil)
        }
    }

    /// Copies a corrupt favorites file aside before a later persist can
    /// overwrite it, so the user's favorites remain recoverable.
    private func quarantineCorruptFile(data: Data?) {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let quarantineURL = fileURL.appendingPathExtension("corrupt-\(stamp)")
        do {
            let contents: Data
            if let data {
                contents = data
            } else {
                contents = try fs.readData(from: fileURL)
            }
            try fs.writeData(contents, to: quarantineURL, options: .atomic)
            try fs.removeItem(at: fileURL)
            NSLog("FavoriteStore quarantined corrupt favorites at %@", quarantineURL.path)
        } catch {
            NSLog("FavoriteStore favorites quarantine failed: %@", error.localizedDescription)
        }
    }

    /// Migrates ids recorded before duplicate-suffix stripping
    /// ("mame:hotd(1)" -> "mame:hotd") so favorites survive the rename.
    nonisolated static func normalized(_ id: String) -> String {
        GameDefinition.duplicateStripped(id) ?? id
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    private func notifyObservers() {
        for handler in observers.values {
            handler()
        }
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
        do {
            try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(names.sorted())
            try fs.writeData(data, to: fileURL, options: .atomic)
        } catch {
            NSLog("FavoriteStore persist failed: %@", error.localizedDescription)
        }
    }
}
