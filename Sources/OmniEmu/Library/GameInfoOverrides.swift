import Foundation

/// User-editable per-game metadata overrides (window-mode Get Info). Every
/// field is optional: nil means "use the value the emulator metadata
/// provides". Overrides are applied in memory over the scanned metadata, so
/// clearing one restores the original value without a rescan.
struct GameInfoOverrides: Codable, Equatable, Sendable {
    /// The title the library shows instead of the game's own (scanned)
    /// title. Display only: metadata lookups keep using the game's own
    /// title, or `matchName` when set.
    var customTitle: String?
    /// What the library sorts the game by ("Legend of Zelda, The"); nil
    /// sorts by the displayed title.
    var sortTitle: String?
    var year: String?
    var genre: String?
    /// nil = use detected controllers; an explicit (possibly empty) set
    /// replaces them.
    var controllerKinds: Set<ControllerKind>?
    /// Take this game's artwork from one agent only; nil follows the
    /// priority order.
    var artworkAgentID: String?
    /// Title, disc serial or MAME set name the agents look the game up
    /// under instead of its own (Plex's "Fix Match").
    var matchName: String?
    /// The entry Find Match chose for `matchName`; nil when the name was
    /// typed.
    var matchedEntry: MatchedEntry?
    /// Path of the disc or copy to boot when the library lists several
    /// files as this game; nil boots the default (the first disc).
    var mediaPath: String?
    /// Whether the game is copied off its network drive to be played; nil
    /// does as its platform.
    var copiesToLocal: Bool?
    /// Whether cabinet mode runs a game with a `LinkedCabinet` once for
    /// each of two players; nil does.
    var playsLinked: Bool?
    /// The words on the marquee of the game's cabinet; nil shows the usual
    /// ones.
    var marqueeText: String?
    /// Slots to show no picture in, whatever the sources have; never an
    /// empty set.
    var emptyMediaSlots: Set<MediaSlot>?
    /// Slots whose picture the user took the spine off; never an empty set.
    var splitMediaSlots: Set<MediaSlot>?

    var isEmpty: Bool {
        self == GameInfoOverrides()
    }
}

/// A source's entry a game is matched to, as Get Info shows it.
struct MatchedEntry: Codable, Equatable, Sendable {
    let title: String
    let sourceName: String
    /// The entry's page in the source.
    let link: URL?
}

/// Persists per-game info overrides as JSON in Application Support.
@MainActor
final class GameInfoOverridesStore {
    private let file: JSONFileStore<[String: GameInfoOverrides]>
    private var overrides: [String: GameInfoOverrides]
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths, fileURL: URL? = nil, fs: FileSystem) {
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

    /// Sets several games' overrides with one save and one notification.
    func setAll(_ values: [String: GameInfoOverrides]) {
        guard !values.isEmpty else { return }
        for (gameID, value) in values {
            if value.isEmpty {
                overrides.removeValue(forKey: gameID)
            } else {
                overrides[gameID] = value
            }
        }
        persist()
        notifyObservers()
    }

    private func persist() {
        file.save(overrides)
    }
}

extension GameInfoOverridesStore: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        guard overrides.carry(moves) else { return }
        persist()
        notifyObservers()
    }
}
