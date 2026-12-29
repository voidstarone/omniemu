import Foundation

/// Plays games off network drives from this Mac's own disk.
@MainActor
protocol LocalGameStoring: AnyObject {
    /// `game` with its file on this Mac, copied there first when it is on a
    /// network drive. `progress` runs only while copying.
    func localGame(for game: GameDefinition, progress: @escaping @MainActor (LocalCopyProgress) -> Void) async throws -> GameDefinition
    /// `game`, as it was before `localGame`, no longer runs.
    func gameEnded(_ game: GameDefinition)
}

/// Gets rid of the copies when OmniEmu quits.
@MainActor
protocol LocalGameDisposing: AnyObject {
    /// Runs after files were put into the recovered folder.
    var onRecovered: ((URL) -> Void)? { get set }
    /// Nothing is on disk that `removeAll` would have to delete.
    var isEmpty: Bool { get }
    /// A copy is in use by a running game, or one given up is not gone yet.
    var isInUse: Bool { get }
    /// Deletes what a crashed run of OmniEmu left.
    func removeLeftovers()
    func removeAll() async
}

enum LocalGameError: LocalizedError, Equatable {
    case noRoom(title: String, needed: Int64, free: Int64)
    case failed(title: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .noRoom(let title, let needed, let free):
            func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            return String(localized: "\(title) does not fit on this Mac: the copy needs \(text(needed)) and \(text(max(free, 0))) can be used. Free some space, or turn off copying for this game in Get Info.")
        case .failed(let title, let reason):
            return String(localized: "\(title) could not be copied to this Mac: \(reason)")
        }
    }
}

/// Keeps the copies of this run of OmniEmu, so playing a game again starts at
/// once, and deletes them when OmniEmu quits. Every run has a folder named
/// after its process, which tells a crashed run's from a running one's.
@MainActor
final class LocalGameStoreImpl: LocalGameStoring, LocalGameDisposing {
    /// What the disk keeps free: emulators and macOS need room as well.
    static let reserve: Int64 = 5 << 30

    /// Runs after files were put into the recovered folder.
    var onRecovered: ((URL) -> Void)?

    private struct Entry: Sendable {
        var copy: LocalGameCopy
        let directory: URL
    }

    private let root: URL
    private let recovered: URL
    private let disk: GameCopyingDisk
    private let isRemote: @Sendable (URL) -> Bool
    private let freeSpace: @Sendable (URL) -> Int64
    private let session: URL
    /// The copies by the original's path, and those paths by last use.
    private var entries: [String: Entry] = [:]
    private var recent: [String] = []
    private var playing: String?
    private var copiesUnderWay = 0
    /// Work on the copies' files goes one after another.
    private var pending: Task<Void, Never>?

    init(
        root: URL,
        recovered: URL,
        disk: GameCopyingDisk,
        processID: Int32,
        isRemote: @escaping @Sendable (URL) -> Bool,
        freeSpace: @escaping @Sendable (URL) -> Int64
    ) {
        self.root = root
        self.recovered = recovered
        self.disk = disk
        self.isRemote = isRemote
        self.freeSpace = freeSpace
        session = root.appendingPathComponent(String(processID), isDirectory: true)
    }

    nonisolated static func availableSpace(at url: URL) -> Int64 {
        let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        // Network shares and other systems' disks only tell the plain one.
        return max(values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeAvailableCapacity ?? 0))
    }

    /// Nothing is on disk that `removeAll` would have to delete.
    var isEmpty: Bool { entries.isEmpty && pending == nil && copiesUnderWay == 0 }
    /// A copy is in use by a running game, or one given up is not gone yet.
    var isInUse: Bool { playing != nil || copiesUnderWay > 0 }

    // MARK: - LocalGameStoring

    func localGame(
        for game: GameDefinition, progress: @escaping @MainActor (LocalCopyProgress) -> Void
    ) async throws -> GameDefinition {
        copiesUnderWay += 1
        defer { copiesUnderWay -= 1 }
        await pending?.value
        try Task.checkCancellation()
        let source = game.mediaURL
        do {
            guard let set = try await files(of: game) else { return game }
            if let entry = entries[source.path], entry.copy.isCurrent(for: set) {
                return handOut(game, entry)
            }
            await remove(source.path)
            guard entries[source.path] == nil else {
                throw LocalGameError.failed(title: game.displayTitle, reason: String(localized: "an older copy holds files that could not be saved."))
            }
            try await makeRoom(for: set, title: game.displayTitle)
            let directory = session.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let title = game.displayTitle
            let copy = try await Self.offMain { [disk] in
                var last = ContinuousClock.now - .seconds(1)
                return try LocalGameCopy.make(of: set, title: title, in: directory, on: disk) { step in
                    guard ContinuousClock.now - last > .milliseconds(200) else { return }
                    last = .now
                    Task { @MainActor in progress(step) }
                }
            }
            let entry = Entry(copy: copy, directory: directory)
            entries[source.path] = entry
            // Cancelled at the last moment: the copy is whole, so it stays.
            recent.append(source.path)
            try Task.checkCancellation()
            return handOut(game, entry)
        } catch let error as LocalGameError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LocalGameError.failed(title: game.displayTitle, reason: error.localizedDescription)
        }
    }

    func gameEnded(_ game: GameDefinition) {
        let path = game.mediaURL.path
        guard playing == path else { return }
        playing = nil
        enqueue { store in
            guard let entry = store.entries[path], let saved = await store.saveChanges(of: entry) else { return }
            store.entries[path] = saved
        }
    }

    // MARK: - Copying

    /// Nil when the game is on this Mac already, or cannot be moved.
    private func files(of game: GameDefinition) async throws -> GameFileSet? {
        let isRemote = isRemote
        let source = game.mediaURL
        // Hard disk images are in a folder named after the set, or after the
        // set it is a clone of.
        let folders = EmulatorBackend.listsSets(emulatorID: game.emulatorID, consoleKey: game.consoleKey)
            ? [source.deletingPathExtension().lastPathComponent, game.cloneOf].compactMap { $0 } : []
        return try await Self.offMain { [disk] in
            guard isRemote(GameFileSet.file(opening: source, on: disk)) else { return nil }
            do {
                return try GameFileSet(game: source, folderNames: folders, on: disk)
            } catch GameFileSet.Failure.scattered {
                NSLog("OmniEmu: %@ names files in other folders; played from where it is", source.path)
                return nil
            }
        }
    }

    private func handOut(_ game: GameDefinition, _ entry: Entry) -> GameDefinition {
        let path = game.mediaURL.path
        recent.removeAll { $0 == path }
        recent.append(path)
        playing = path
        let folder = LocalGameCopy.files(in: entry.directory, source: entry.copy.source)
        return game.loading(from: folder.appendingPathComponent(game.mediaURL.lastPathComponent))
    }

    /// Deletes older copies when the disk is too full for another.
    private func makeRoom(for set: GameFileSet, title: String) async throws {
        try disk.createDirectory(at: session, withIntermediateDirectories: true)
        var free = freeSpace(session) - Self.reserve
        let unused = recent.filter { $0 != playing }
        let reclaimable = unused.reduce(Int64(0)) { $0 + (entries[$1]?.copy.size ?? 0) }
        guard free + reclaimable >= set.size else {
            throw LocalGameError.noRoom(title: title, needed: set.size, free: free + reclaimable)
        }
        for path in unused where free < set.size {
            free += entries[path]?.copy.size ?? 0
            await remove(path)
        }
    }

    private static func offMain<Result: Sendable>(_ work: @escaping @Sendable () throws -> Result) async throws -> Result {
        let task = Task.detached(priority: .userInitiated) { try work() }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    // MARK: - Saving and deleting

    private func enqueue(_ work: @escaping @MainActor (LocalGameStoreImpl) async -> Void) {
        let previous = pending
        let task = Task {
            await previous?.value
            await work(self)
        }
        pending = task
        Task {
            await task.value
            if pending == task { pending = nil }
        }
    }

    /// The entry once nothing in it would be lost with it; nil when a file
    /// could not be saved anywhere.
    private func saveChanges(of entry: Entry) async -> Entry? {
        let recovered = recovered
        do {
            let (saved, hasRecovered) = try await Self.offMain { [disk] in
                var entry = entry
                let hasRecovered = try entry.copy.saveChanges(from: entry.directory, recovered: recovered, on: disk)
                return (entry, hasRecovered)
            }
            if hasRecovered { onRecovered?(recovered) }
            return saved
        } catch {
            NSLog("OmniEmu: changes of %@ stay in %@: %@", entry.copy.title, entry.directory.path, error.localizedDescription)
            return nil
        }
    }

    private func forget(_ path: String) {
        entries[path] = nil
        recent.removeAll { $0 == path }
    }

    private func remove(_ path: String) async {
        guard let entry = entries[path], await saveChanges(of: entry) != nil else { return }
        forget(path)
        await delete(entry.directory)
    }

    private func delete(_ directory: URL) async {
        await Task.detached(priority: .userInitiated) { [disk] in
            do {
                try disk.removeItem(at: directory)
            } catch CocoaError.fileNoSuchFile {
            } catch {
                NSLog("OmniEmu: cannot delete %@: %@", directory.path, error.localizedDescription)
            }
        }.value
    }

    /// Deletes this run's copies. One still being played stays, for the
    /// next start to clear away.
    func removeAll() async {
        await pending?.value
        for path in recent where path != playing { await remove(path) }
        if entries.isEmpty, copiesUnderWay == 0 { await delete(session) }
    }

    /// Clears away what runs that crashed left behind.
    func removeLeftovers() {
        let root = root
        let own = session.lastPathComponent
        let disk = disk
        enqueue { store in
            let entries = await Task.detached { () -> [(session: URL, entry: Entry?, directory: URL)] in
                let sessions = (try? disk.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [])) ?? []
                return sessions
                    .filter { url in
                        guard url.lastPathComponent != own, let id = Int32(url.lastPathComponent) else { return false }
                        return kill(id, 0) != 0 && errno == ESRCH
                    }
                    .flatMap { session in
                        ((try? disk.contentsOfDirectory(at: session, includingPropertiesForKeys: nil, options: [])) ?? []).map { directory in
                            (session, LocalGameCopy.left(in: directory, on: disk).map { Entry(copy: $0, directory: directory) }, directory)
                        } + [(session, nil, session)]
                    }
            }.value
            var kept: Set<URL> = []
            for (session, entry, directory) in entries {
                if let entry, await store.saveChanges(of: entry) == nil {
                    kept.insert(session)
                } else if directory != session || !kept.contains(session) {
                    await store.delete(directory)
                }
            }
        }
    }
}
