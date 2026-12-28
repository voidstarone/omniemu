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
            return LibraryScanBarContent(text: String(localized: "Scanning…"), fraction: nil)
        }
        let total = max(summary.totalGames, 1)
        let counted = String(localized: "\(summary.completedGames) of \(summary.totalGames) games")
        return LibraryScanBarContent(
            text: "\(activity(summary.stage)) — \(counted)",
            fraction: Double(summary.completedGames) / Double(total)
        )
    }

    /// Short label on a tile's artwork.
    static func overlay(for state: GameWorkState) -> String {
        switch state {
        case .queued: return String(localized: "Queued")
        case .processing: return String(localized: "Updating…")
        }
    }

    /// VoiceOver value of a tile; nil when the game is ready.
    static func accessibilityValue(for state: GameWorkState?) -> String? {
        switch state {
        case .queued: return String(localized: "Waiting for artwork and details")
        case .processing: return String(localized: "Updating artwork and details")
        case nil: return nil
        }
    }

    private static func activity(_ stage: MetadataWorkStage?) -> String {
        switch stage {
        case .artwork: return String(localized: "Downloading artwork")
        case .info: return String(localized: "Looking up game details")
        case .matching: return String(localized: "Matching games")
        case nil: return String(localized: "Preparing artwork and details")
        }
    }
}
