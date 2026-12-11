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
    private let file: JSONFileStore<[String: GameInfoOverrides]>
    private var overrides: [String: GameInfoOverrides]
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        let file = JSONFileStore<[String: GameInfoOverrides]>(
            fileURL: fileURL ?? paths.supportDirectory.appendingPathComponent("game-info.json"),
            fs: fs,
            label: "GameInfoOverridesStore"
        )
        self.file = file
        // Empty entries are dropped so the file never grows with no-ops.
        overrides = file.load { $0.filter { !$0.value.isEmpty } } ?? [:]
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
        file.save(overrides)
    }
}
