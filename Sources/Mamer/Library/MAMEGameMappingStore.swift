import Foundation

/// Persists per-game MAME device assignments, keyed by rom set name, as
/// JSON in Application Support. Separate from config.plist so per-game
/// edits never bloat or risk the main config, and so the store can be
/// shared between the Get Info panel (editor) and the MAME provider
/// (launch) without reloading.
@MainActor
final class MAMEGameMappingStore {
    private let fileURL: URL
    private let fs: FileSystem
    private var mappings: [String: MAMEGameMapping] = [:]
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        self.fileURL = fileURL ?? paths.supportDirectory.appendingPathComponent("mame-game-mappings.json")
        self.fs = fs
        guard fs.fileExists(atPath: self.fileURL.path) else { return }
        do {
            let data = try fs.readData(from: self.fileURL)
            do {
                mappings = try JSONDecoder().decode([String: MAMEGameMapping].self, from: data)
                // Drop empty entries so the file never grows with no-ops.
                let cleaned = mappings.filter { !$0.value.isEmpty }
                if cleaned.count != mappings.count {
                    mappings = cleaned
                    persist()
                }
            } catch {
                NSLog("MAMEGameMappingStore decode failed: %@", error.localizedDescription)
                quarantineCorruptFile(data: data)
            }
        } catch {
            NSLog("MAMEGameMappingStore read failed: %@", error.localizedDescription)
            quarantineCorruptFile(data: nil)
        }
    }

    /// Copies a corrupt store aside before a later persist can overwrite
    /// it, so the user's edits remain recoverable.
    private func quarantineCorruptFile(data: Data?) {
        CorruptFileQuarantine.quarantine(fileAt: fileURL, data: data, fs: fs)
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }

    func removeObserver(_ token: UUID) {
        observers.remove(token)
    }

    func mapping(for shortName: String) -> MAMEGameMapping? {
        mappings[shortName]
    }

    /// Immutable copy of all overrides, for ctrlr file generation.
    func snapshot() -> [String: MAMEGameMapping] {
        mappings
    }

    func set(_ value: MAMEGameMapping, for shortName: String) {
        if value.isEmpty {
            mappings.removeValue(forKey: shortName)
        } else {
            mappings[shortName] = value
        }
        persist()
        observers.notify(())
    }

    private func persist() {
        do {
            try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(mappings)
            try fs.writeData(data, to: fileURL, options: .atomic)
        } catch {
            NSLog("MAMEGameMappingStore persist failed: %@", error.localizedDescription)
        }
    }
}
