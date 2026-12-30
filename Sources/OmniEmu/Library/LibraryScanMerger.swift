import Foundation

/// The pure rules for turning raw provider output into the library list:
/// duplicate removal, one listing per game (`GameGrouping`), favorite
/// flags, availability of disconnected volumes, and merging a fresh scan
/// over the previous entries.
enum LibraryScanMerger {
    struct Merged: Equatable {
        let entries: [GameDefinition]
        /// Duplicate ids dropped from the fresh results.
        let droppedDuplicates: Int
        /// Where what was saved for games listed by another emulator belongs.
        var moves: [GameDataMove] = []
    }

    /// Merges a scan over the previous library.
    ///
    /// Previous entries survive when their id is not in the fresh results
    /// and either their provider did not finish (`unfinishedEmulatorIDs`,
    /// e.g. a scan that timed out) or their media sits on a volume that is
    /// still disconnected: they keep listing (greyed, unlaunchable)
    /// instead of vanishing until the drive or provider comes back. Fresh
    /// results win otherwise, so a reconnected drive replaces stale entries.
    /// A file several emulators found lists under the one that is `runner` of
    /// its console.
    static func merge(
        fresh: [GameDefinition],
        previous: [GameDefinition],
        unfinishedEmulatorIDs: Set<String> = [],
        places: MediaPlaces,
        favoriteIDs: Set<String>,
        runner: (_ consoleKey: String) -> String? = { _ in nil }
    ) -> Merged {
        var merged = applyingFavorites(deduped(fresh, places: places), favoriteIDs: favoriteIDs)
        let dropped = fresh.count - merged.count
        let freshIDs = Set(merged.map(\.id))
        let kept = previous.filter { entry in
            guard !freshIDs.contains(entry.id) else { return false }
            if unfinishedEmulatorIDs.contains(entry.emulatorID) { return true }
            guard let root = LibraryVolumeTracker.volumeRoot(entry.mediaURL.path) else { return false }
            return !places.mounted.contains(root)
        }
        let single = SingleListing.of(merged + kept, runner: runner)
        merged = GameGrouping.grouped(single.games, places: places)
        merged = markAvailability(merged, mountedRoots: places.mounted)
        merged.sort(by: GameTitleOrder.areInIncreasingOrder)
        return Merged(entries: merged, droppedDuplicates: dropped, moves: single.moves)
    }

    /// The stored library as it lists: duplicates dropped and files of
    /// one game grouped, for caches written before grouping existed.
    static func listed(_ stored: [GameDefinition], places: MediaPlaces) -> [GameDefinition] {
        GameGrouping.grouped(deduped(stored, places: places), places: places)
    }

    /// Drops all but one entry of an id: the one that is easiest to read, so
    /// a copy on this Mac before one on a share, then the first occurrence.
    /// The same rom set may legitimately be scanned twice (a set in two
    /// configured directories, or cue/bin disc pairs), but must list once.
    /// An entry whose file name matches the real set name wins over a browser
    /// duplicate like "hotd(1).zip", even when the duplicate scans first.
    static func deduped(_ games: [GameDefinition], places: MediaPlaces) -> [GameDefinition] {
        var byID: [String: GameDefinition] = [:]
        var order: [String] = []
        for game in games {
            if let existing = byID[game.id] {
                if isBetter(game, than: existing, places) {
                    byID[game.id] = game
                }
            } else {
                byID[game.id] = game
                order.append(game.id)
            }
        }
        return order.compactMap { byID[$0] }
    }

    private static func isBetter(_ game: GameDefinition, than other: GameDefinition, _ places: MediaPlaces) -> Bool {
        guard isExactName(game) == isExactName(other) else { return isExactName(game) }
        return places.reach(of: game.mediaURL) < places.reach(of: other.mediaURL)
    }

    private static func isExactName(_ game: GameDefinition) -> Bool {
        game.mediaURL.deletingPathExtension().lastPathComponent == game.setName
    }

    static func applyingFavorites(_ games: [GameDefinition], favoriteIDs: Set<String>) -> [GameDefinition] {
        var result = games
        for index in result.indices {
            result[index].isFavorite = favoriteIDs.contains(result[index].id)
        }
        return result
    }

    /// Marks games whose media sits on an unmounted volume as unavailable.
    /// Local paths and mounted volumes stay available.
    static func markAvailability(_ games: [GameDefinition], mountedRoots: Set<String>) -> [GameDefinition] {
        games.map { game in
            guard let root = LibraryVolumeTracker.volumeRoot(game.mediaURL.path),
                  !mountedRoots.contains(root) else { return game }
            var copy = game
            copy.available = false
            return copy
        }
    }
}

/// Progress of one scan across the providers, which load one after
/// another. A value type so the scan's state is one thing that is either
/// present (scanning) or absent, instead of flags and a recursive
/// accumulator.
struct LibraryScanState {
    let generation: Int
    private var games: [String: [GameDefinition]] = [:]

    init(generation: Int) {
        self.generation = generation
    }

    var finishedProviderIDs: Set<String> { Set(games.keys) }

    mutating func record(providerID: String, games: [GameDefinition]) {
        self.games[providerID] = games
    }

    func isComplete(providerIDs: [String]) -> Bool {
        providerIDs.allSatisfy { games[$0] != nil }
    }

    /// The finished providers' games in the order of `providerIDs`,
    /// whichever finished first.
    func accumulated(providerIDs: [String]) -> [GameDefinition] {
        providerIDs.flatMap { games[$0] ?? [] }
    }
}

/// The providers a scan ended without, still at work.
@MainActor
struct OverdueProviders {
    let generation: Int
    var loading: [EmulatorProvider]
    /// Whether the scan asked every provider there is.
    let isWholeLibrary: Bool

    /// Every provider has reported since the scan began.
    var isSettled: Bool { isWholeLibrary && loading.isEmpty }

    /// The provider, once; nil when nothing is expected of it.
    mutating func take(_ providerID: String, generation: Int) -> EmulatorProvider? {
        guard generation == self.generation, let index = loading.firstIndex(where: { $0.id == providerID }) else { return nil }
        return loading.remove(at: index)
    }
}
