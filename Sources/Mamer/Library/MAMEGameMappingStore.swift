import Foundation

/// Persists per-game MAME device assignments, keyed by rom set name, as
/// JSON in Application Support. Separate from config.plist so per-game
/// edits never bloat or risk the main config, and so the store can be
/// shared between the Get Info panel (editor) and the MAME provider
/// (launch) without reloading.
@MainActor
final class MAMEGameMappingStore {
    private let file: JSONFileStore<[String: MAMEGameMapping]>
    private var mappings: [String: MAMEGameMapping]
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        let file = JSONFileStore<[String: MAMEGameMapping]>(
            fileURL: fileURL ?? paths.supportDirectory.appendingPathComponent("mame-game-mappings.json"),
            fs: fs,
            label: "MAMEGameMappingStore"
        )
        self.file = file
        // Empty entries are dropped so the file never grows with no-ops.
        mappings = file.load { $0.filter { !$0.value.isEmpty } } ?? [:]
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
        file.save(mappings)
    }
}
