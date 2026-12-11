import Foundation

/// The per-game work that follows a library scan, in the order a game
/// usually goes through it.
enum MetadataWorkStage: Int, CaseIterable, Sendable {
    /// Downloading the game's artwork.
    case artwork
    /// Asking the info agents about the game.
    case info
    /// Searching the match sources for a game nobody matched yet.
    case matching
}

/// What a grid tile shows while its game has work outstanding. A game
/// with no work outstanding is ready and has no state (nil).
enum GameWorkState: Equatable, Sendable {
    /// Waiting for its turn.
    case queued
    /// Being worked on right now.
    case processing
}

/// The port the metadata pipeline reports per-game work into. Every game
/// passed to `queue` must later be passed to `finish` once for the same
/// stage, whatever the outcome (an image found, none, a failure): a
/// failure is finished work, never a stuck state. `begin` and `finish`
/// for work that was never queued are ignored, so work the user asked for
/// one game (Get Info) does not show as library progress.
@MainActor
protocol MetadataWorkReporting: AnyObject, Sendable {
    func queue(_ gameIDs: [String], for stage: MetadataWorkStage)
    func begin(_ gameID: String, stage: MetadataWorkStage)
    func finish(_ gameID: String, stage: MetadataWorkStage)
}

/// The port the library reports its media walk into: providers are
/// listing games, so there is nothing per game to show yet.
@MainActor
protocol LibraryFileScanReporting: AnyObject {
    func setScanningFiles(_ scanning: Bool)
}

/// Overall progress, for the window's progress bar.
struct LibraryScanSummary: Equatable, Sendable {
    /// The providers are walking the media directories: the count of
    /// games is not known yet.
    var isScanningFiles = false
    /// The stage most recently started, while games have work left.
    var stage: MetadataWorkStage?
    /// Games of this run whose work is all done.
    var completedGames = 0
    /// Games that had work queued in this run.
    var totalGames = 0

    static let idle = LibraryScanSummary()

    /// Anything left to show; false once everything is ready.
    var isActive: Bool { isScanningFiles || completedGames < totalGames }
}

/// One change to the progress: the games whose tile state changed, and the
/// summary after it.
struct LibraryScanChange: Equatable, Sendable {
    let changedGameIDs: Set<String>
    let summary: LibraryScanSummary
}

/// Read side of the scan progress, for the windows.
@MainActor
protocol LibraryScanProgress: AnyObject {
    var summary: LibraryScanSummary { get }
    /// Nil when the game is ready (nothing queued or running for it).
    func state(for gameID: String) -> GameWorkState?
    @discardableResult
    func addObserver(_ handler: @escaping (LibraryScanChange) -> Void) -> UUID
    func removeObserver(_ token: UUID)
}

/// Tracks a library scan and the metadata work after it: which games wait
/// for work, which are being worked on, and how many of this run's games
/// are done. A run starts when the first work is queued (or the media walk
/// starts) and ends when nothing is left; the counts then start over, so
/// the next scan counts from zero.
@MainActor
final class LibraryScanProgressImpl: LibraryScanProgress, MetadataWorkReporting, LibraryFileScanReporting {
    /// Units of work still to finish per game and stage. A game can be
    /// queued for the same stage more than once (two batches overlap);
    /// each needs its own `finish`.
    private var outstanding: [String: [MetadataWorkStage: Int]] = [:]
    /// Stages currently running per game.
    private var running: [String: Set<MetadataWorkStage>] = [:]
    /// Every game that had work queued in this run.
    private var runGames: Set<String> = []
    private var isScanningFiles = false
    private var lastStage: MetadataWorkStage?
    private var observers = ObserverRegistry<LibraryScanChange>()

    init() {}

    var summary: LibraryScanSummary {
        LibraryScanSummary(
            isScanningFiles: isScanningFiles,
            stage: outstanding.isEmpty ? nil : lastStage,
            completedGames: runGames.count - outstanding.count,
            totalGames: runGames.count
        )
    }

    func state(for gameID: String) -> GameWorkState? {
        if running[gameID]?.isEmpty == false { return .processing }
        return outstanding[gameID] == nil ? nil : .queued
    }

    @discardableResult
    func addObserver(_ handler: @escaping (LibraryScanChange) -> Void) -> UUID {
        observers.add(handler)
    }

    func removeObserver(_ token: UUID) {
        observers.remove(token)
    }

    // MARK: - LibraryFileScanReporting

    func setScanningFiles(_ scanning: Bool) {
        guard scanning != isScanningFiles else { return }
        isScanningFiles = scanning
        endRunIfDone()
        notify([])
    }

    // MARK: - MetadataWorkReporting

    func queue(_ gameIDs: [String], for stage: MetadataWorkStage) {
        guard !gameIDs.isEmpty else { return }
        var changed: Set<String> = []
        for id in gameIDs {
            if outstanding[id] == nil { changed.insert(id) }
            outstanding[id, default: [:]][stage, default: 0] += 1
            runGames.insert(id)
        }
        notify(changed)
    }

    func begin(_ gameID: String, stage: MetadataWorkStage) {
        guard (outstanding[gameID]?[stage] ?? 0) > 0 else { return }
        let before = state(for: gameID)
        running[gameID, default: []].insert(stage)
        lastStage = stage
        notify(before == .processing ? [] : [gameID])
    }

    func finish(_ gameID: String, stage: MetadataWorkStage) {
        guard let count = outstanding[gameID]?[stage], count > 0 else { return }
        let before = state(for: gameID)
        outstanding[gameID]?[stage] = count == 1 ? nil : count - 1
        // The unit that ran is done; a further unit of the same stage
        // waits until its own `begin`.
        running[gameID]?.remove(stage)
        if outstanding[gameID]?.isEmpty == true {
            outstanding[gameID] = nil
            running[gameID] = nil
        } else if running[gameID]?.isEmpty == true {
            running[gameID] = nil
        }
        endRunIfDone()
        notify(state(for: gameID) == before ? [] : [gameID])
    }

    // MARK: - Run

    /// With nothing left, the run is over: the next work starts a new
    /// count.
    private func endRunIfDone() {
        guard outstanding.isEmpty, !isScanningFiles else { return }
        runGames.removeAll()
        lastStage = nil
    }

    private func notify(_ changed: Set<String>) {
        observers.notify(LibraryScanChange(changedGameIDs: changed, summary: summary))
    }
}
