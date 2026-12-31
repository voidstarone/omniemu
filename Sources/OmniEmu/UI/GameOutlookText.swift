import Foundation

/// The words for how a game will likely run.
extension GameOutlook {
    /// One line: "Playable · Full speed".
    var summary: String {
        // The speed of a game that does not start is nobody's concern.
        level.isPlayed ? "\(levelTitle) · \(speed.title)" : levelTitle
    }

    /// Where the line comes from, and how far to trust it.
    var explanation: String {
        [source, level.isPlayed ? speedNote : nil].compactMap { $0 }.joined(separator: " ")
    }

    /// Only a rating is put as a fact.
    private var levelTitle: String {
        guard isRated else {
            return level >= .playable ? String(localized: "Should run well") : String(localized: "May have problems")
        }
        return switch level {
        case .perfect: String(localized: "Runs perfectly")
        case .playable: String(localized: "Playable")
        case .flawed: String(localized: "Runs with problems")
        case .menus: String(localized: "Stops before the game starts")
        case .broken: String(localized: "Does not work")
        }
    }

    private var source: String {
        guard let list else { return String(localized: "This is what to expect of \(coreName), as there are no ratings of single games.") }
        guard isRated else {
            return String(localized: "The \(list.name) compatibility list does not have this game, so this is what to expect of \(coreName).")
        }
        return list.isFromPlayers
            ? String(localized: "As rated in the \(list.name) compatibility list, mostly on other computers. Your Mac may do better or worse.")
            : String(localized: "As rated by \(list.name) itself.")
    }

    private var speedNote: String {
        chipName.map { String(localized: "The speed is an estimate for this Mac (\($0)).") }
            ?? String(localized: "The speed is an estimate for this Mac.")
    }
}

private extension ExpectedSpeed {
    var title: String {
        switch self {
        case .full: String(localized: "Full speed")
        case .mostlyFull: String(localized: "Mostly full speed")
        case .slow: String(localized: "May be slow")
        case .varied: String(localized: "Speed depends on the game")
        }
    }
}
