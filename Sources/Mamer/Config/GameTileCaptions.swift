import Foundation

/// Which details the library grids print under each game's title. The
/// title itself always shows; the console and the year are separate
/// settings so either line item can be turned off.
struct GameTileCaptions: Codable, Equatable, Sendable {
    var showConsole: Bool = true
    var showYear: Bool = true

    init(showConsole: Bool = true, showYear: Bool = true) {
        self.showConsole = showConsole
        self.showYear = showYear
    }

    /// Whether the line under the title is shown at all.
    var showsSubtitle: Bool { showConsole || showYear }

    /// The line under the title, e.g. "PlayStation 2 · 2001": the enabled
    /// parts the game has, or nil when none is left.
    func subtitle(console: String, year: String?) -> String? {
        var parts: [String] = []
        if showConsole, let console = Self.nonEmpty(console) {
            parts.append(console)
        }
        if showYear, let year = Self.nonEmpty(year) {
            parts.append(year)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case showConsole
        case showYear
    }

    /// A missing or damaged key keeps its default rather than dropping
    /// the user's other choice.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showConsole = (try? container.decodeIfPresent(Bool.self, forKey: .showConsole)) ?? true
        showYear = (try? container.decodeIfPresent(Bool.self, forKey: .showYear)) ?? true
    }
}
