import Foundation

/// User-editable per-game metadata overrides (window-mode Get Info). Every
/// field is optional: nil means "use the value the emulator metadata
/// provides". Overrides are applied in memory over the scanned metadata, so
/// clearing one restores the original value without a rescan.
struct GameInfoOverrides: Codable, Equatable, Sendable {
    var year: String?
    var genre: String?
    /// nil = use detected controllers; an explicit (possibly empty) set
    /// replaces them.
    var controllerKinds: Set<ControllerKind>?

    var isEmpty: Bool {
        year == nil && genre == nil && controllerKinds == nil
    }
}

/// Persists per-game info overrides as JSON in Application Support.
@MainActor
final class GameInfoOverridesStore {
    private let fileURL: URL
    private let fs: FileSystem
    private var overrides: [String: GameInfoOverrides] = [:]
    private var observers: [UUID: () -> Void] = [:]

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        self.fileURL = fileURL ?? paths.supportDirectory.appendingPathComponent("game-info.json")
        self.fs = fs
        guard fs.fileExists(atPath: self.fileURL.path) else { return }
        do {
            let data = try fs.readData(from: self.fileURL)
            do {
                overrides = try JSONDecoder().decode([String: GameInfoOverrides].self, from: data)
                // Drop empty entries so the file never grows with no-ops.
                let cleaned = overrides.filter { !$0.value.isEmpty }
                if cleaned.count != overrides.count {
                    overrides = cleaned
                    persist()
                }
            } catch {
                NSLog("GameInfoOverridesStore decode failed: %@", error.localizedDescription)
                quarantineCorruptFile(data: data)
            }
        } catch {
            NSLog("GameInfoOverridesStore read failed: %@", error.localizedDescription)
            quarantineCorruptFile(data: nil)
        }
    }

    /// Copies a corrupt overrides file aside before a later persist can
    /// overwrite it, so the user's edits remain recoverable.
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
            NSLog("GameInfoOverridesStore quarantined corrupt file at %@", quarantineURL.path)
        } catch {
            NSLog("GameInfoOverridesStore quarantine failed: %@", error.localizedDescription)
        }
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

    func overrides(for gameID: String) -> GameInfoOverrides {
        overrides[gameID] ?? GameInfoOverrides()
    }

    func set(_ value: GameInfoOverrides, for gameID: String) {
        if value.isEmpty {
            overrides.removeValue(forKey: gameID)
        } else {
            overrides[gameID] = value
        }
        persist()
        notifyObservers()
    }

    private func persist() {
        do {
            try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(overrides)
            try fs.writeData(data, to: fileURL, options: .atomic)
        } catch {
            NSLog("GameInfoOverridesStore persist failed: %@", error.localizedDescription)
        }
    }
}
