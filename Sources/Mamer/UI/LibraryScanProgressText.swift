import Foundation

/// What the library window's progress bar shows: its text, and how far
/// along it is (nil: indeterminate, the total is not known yet).
struct LibraryScanBarContent: Equatable {
    let text: String
    let fraction: Double?
}

/// AppKit-free copy for the scan progress bar and the tile overlays.
enum LibraryScanProgressText {
    /// Nil once everything is ready: the bar goes away.
    static func bar(for summary: LibraryScanSummary) -> LibraryScanBarContent? {
        guard summary.isActive else { return nil }
        if summary.isScanningFiles {
            return LibraryScanBarContent(text: "Scanning game folders…", fraction: nil)
        }
        let total = max(summary.totalGames, 1)
        let counted = "\(summary.completedGames) of \(summary.totalGames) \(summary.totalGames == 1 ? "game" : "games")"
        return LibraryScanBarContent(
            text: "\(activity(summary.stage)) — \(counted)",
            fraction: Double(summary.completedGames) / Double(total)
        )
    }

    /// Short label on a tile's artwork.
    static func overlay(for state: GameWorkState) -> String {
        switch state {
        case .queued: return "Queued"
        case .processing: return "Updating…"
        }
    }

    /// VoiceOver value of a tile; nil when the game is ready.
    static func accessibilityValue(for state: GameWorkState?) -> String? {
        switch state {
        case .queued: return "Waiting for artwork and details"
        case .processing: return "Updating artwork and details"
        case nil: return nil
        }
    }

    private static func activity(_ stage: MetadataWorkStage?) -> String {
        switch stage {
        case .artwork: return "Downloading artwork"
        case .info: return "Looking up game details"
        case .matching: return "Matching games"
        case nil: return "Preparing artwork and details"
        }
    }
}
