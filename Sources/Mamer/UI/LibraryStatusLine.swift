import Foundation

/// AppKit-free copy for the desktop library's status bar and empty-state
/// overlay.
enum LibraryStatusLine {
    /// Title, year and publisher of the selected game; a prompt (or the
    /// scanning note) when nothing is selected.
    static func text(selected: GameDefinition?, isScanning: Bool) -> String {
        guard let selected else {
            return isScanning ? "Scanning…" : "Select a game"
        }
        var parts = [selected.displayTitle]
        if let year = selected.year, !year.isEmpty { parts.append("(\(year))") }
        if let publisher = selected.publisher, !publisher.isEmpty { parts.append(publisher) }
        return parts.joined(separator: "  ")
    }

    static func countText(visibleGames: Int) -> String {
        "\(visibleGames) games"
    }

    /// Message covering the grid while the library is empty; nil once any
    /// entry exists (cached entries stay visible while a scan runs).
    static func overlayMessage(isScanning: Bool, isEmpty: Bool) -> String? {
        guard isEmpty else { return nil }
        return isScanning
            ? "Scanning game library…"
            : "No games found. Add rom directories in config.plist."
    }
}
