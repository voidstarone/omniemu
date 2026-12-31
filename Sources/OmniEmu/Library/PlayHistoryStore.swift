import Clocks
import Foundation

/// Told about every game that starts.
@MainActor
protocol PlayRecording: AnyObject {
    func recordPlay(of gameID: String)
}

/// Knows when games were last played.
@MainActor
protocol PlayHistoryReading: AnyObject {
    /// By game id.
    var lastPlayed: [String: Date] { get }
    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID
    func removeObserver(_ token: UUID)
}

/// Persists when each game was last played as JSON in Application Support.
@MainActor
final class PlayHistoryStore: PlayRecording, PlayHistoryReading {
    private let file: JSONFileStore<[String: Date]>
    private let clock: DateClock
    private(set) var lastPlayed: [String: Date]
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths, fs: FileSystem, clock: DateClock) {
        file = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("play-history.json"),
            fs: fs,
            label: "PlayHistoryStore"
        )
        self.clock = clock
        lastPlayed = file.load() ?? [:]
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }

    func removeObserver(_ token: UUID) {
        observers.remove(token)
    }

    func recordPlay(of gameID: String) {
        lastPlayed[gameID] = clock.now
        changed()
    }

    private func changed() {
        file.save(lastPlayed)
        observers.notify(())
    }
}

extension PlayHistoryStore: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        guard lastPlayed.carry(moves) else { return }
        changed()
    }
}
