import Foundation

/// Saves a running game's place and quits it, for the in-game overlay.
@MainActor
protocol GameSuspending: AnyObject {
    /// Whether the running `game` can be saved from outside right now.
    func canSuspend(_ game: GameDefinition) -> Bool
    /// Asks the emulator to save and quit. The emulator does both on its
    /// own time; the process exiting is the sign that it is done.
    func requestSuspend(_ game: GameDefinition, pid: Int32)
    /// Withdraws a request the emulator did not act on.
    func cancelRequest(_ game: GameDefinition)
    /// The game's process is gone. `requestedAt` is when it was asked to
    /// save, nil when it ended any other way. True when a state written
    /// since then was found: the next launch continues from it.
    func gameEnded(_ game: GameDefinition, suspendRequestedAt requestedAt: Date?) -> Bool
}

/// The launch side: readies an emulator to be suspended later, and makes
/// it continue a suspended game.
@MainActor
protocol GameResuming: AnyObject {
    /// Runs before the emulator is spawned; returns the arguments that make
    /// it continue `game`, empty for a fresh start.
    func prepareForLaunch(of game: GameDefinition) -> [String]
    /// Runs after the emulator exited or failed to start.
    func launchEnded(_ game: GameDefinition)
}

/// How one emulator is made to save, quit and continue.
@MainActor
protocol GameSuspendBackend: AnyObject {
    func prepareForLaunch(of game: GameDefinition, resuming state: URL?) -> [String]
    func launchEnded()
    func canSuspend(_ game: GameDefinition) -> Bool
    func requestSuspend(_ game: GameDefinition, pid: Int32)
    func cancelRequest()
    /// The state the emulator wrote for `game` at or after `date`.
    func savedState(of game: GameDefinition, since date: Date) -> URL?
}

/// Routes each game to its emulator's backend and remembers which games
/// wait to be continued.
@MainActor
final class GameSuspensionImpl: GameSuspending, GameResuming {
    private let backends: [String: GameSuspendBackend]
    private let store: SuspendedGameStore

    init(backends: [String: GameSuspendBackend], store: SuspendedGameStore) {
        self.backends = backends
        self.store = store
    }

    func canSuspend(_ game: GameDefinition) -> Bool {
        backends[game.emulatorID]?.canSuspend(game) ?? false
    }

    func requestSuspend(_ game: GameDefinition, pid: Int32) {
        backends[game.emulatorID]?.requestSuspend(game, pid: pid)
    }

    func cancelRequest(_ game: GameDefinition) {
        backends[game.emulatorID]?.cancelRequest()
    }

    func gameEnded(_ game: GameDefinition, suspendRequestedAt requestedAt: Date?) -> Bool {
        let state = requestedAt.flatMap { backends[game.emulatorID]?.savedState(of: game, since: $0) }
        // Any other ending forgets the old state: the user quit after it.
        store.setState(state, for: game.id)
        return state != nil
    }

    func prepareForLaunch(of game: GameDefinition) -> [String] {
        backends[game.emulatorID]?.prepareForLaunch(of: game, resuming: store.state(for: game.id)) ?? []
    }

    func launchEnded(_ game: GameDefinition) {
        backends[game.emulatorID]?.launchEnded()
    }
}

/// Which games were left through "Save & Back to Mamer", and the emulator's
/// state file for each. Only the reference is Mamer's; the files belong to
/// the emulators and are never deleted here.
@MainActor
final class SuspendedGameStore {
    private let file: JSONFileStore<[String: String]>
    private let fs: FileSystem
    private var paths: [String: String]

    init(paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        file = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("suspended-games.json"),
            fs: fs,
            label: "SuspendedGameStore"
        )
        self.fs = fs
        self.paths = file.load() ?? [:]
    }

    /// Nil when the game was not suspended or its state has been deleted.
    func state(for gameID: String) -> URL? {
        guard let path = paths[gameID], fs.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    func setState(_ state: URL?, for gameID: String) {
        guard paths[gameID] != state?.path else { return }
        paths[gameID] = state?.path
        file.save(paths)
    }
}

/// Finds the state file an emulator just wrote.
protocol SavedStateFinding {
    /// The newest file below `directory` whose name matches, modified at or
    /// after `date`.
    func newestFile(in directory: URL, since date: Date, where matches: (String) -> Bool) -> URL?
}

struct SavedStateFinderImpl: SavedStateFinding {
    func newestFile(in directory: URL, since date: Date, where matches: (String) -> Bool) -> URL? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
        var newest: (url: URL, date: Date)?
        while let url = files?.nextObject() as? URL {
            guard matches(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, (values.fileSize ?? 0) > 0,
                  let modified = values.contentModificationDate,
                  // Some volumes store whole seconds only.
                  modified.timeIntervalSince(date) > -1,
                  modified > newest?.date ?? .distantPast else { continue }
            newest = (url, modified)
        }
        return newest?.url
    }
}
