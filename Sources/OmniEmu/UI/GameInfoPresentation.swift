import Foundation

/// AppKit-free rules behind the Get Info panel's genre popup: which options
/// it offers for a game's override and which one is selected.
struct GameInfoGenreMenu: Equatable {
    struct Option: Equatable {
        let title: String
        /// The genre stored in the override; nil is "Auto" (use metadata).
        let genre: String?
    }

    let options: [Option]
    let selectedIndex: Int

    /// "Auto" first, then a "(custom)" entry when the override holds a genre
    /// outside the known buckets, then every bucket in display order. The
    /// override's genre is selected; no override selects "Auto".
    init(overrideGenre: String?, buckets: [String] = GameGenre.allBuckets) {
        var options = [Option(title: String(localized: "Auto"), genre: nil)]
        if let custom = overrideGenre, !buckets.contains(custom) {
            options.append(Option(title: String(localized: "\(custom) (custom)"), genre: custom))
        }
        options.append(contentsOf: buckets.map { Option(title: GameGenre.title(ofBucket: $0), genre: $0) })
        self.options = options
        if let overrideGenre, let index = options.firstIndex(where: { $0.genre == overrideGenre }) {
            selectedIndex = index
        } else {
            selectedIndex = 0
        }
    }
}

/// AppKit-free rules behind the Get Info panel's artwork source popup.
struct GameInfoArtworkMenu: Equatable {
    struct Option: Equatable {
        let title: String
        /// The agent the game is pinned to; nil follows the priority order.
        let agentID: String?
    }

    let options: [Option]
    let selectedIndex: Int

    /// "Automatic" first, then the sources that cover the game in
    /// priority order. A pin to a source that no longer covers the game
    /// (switched off, platform removed) shows as "Automatic", which is how
    /// the fetcher treats it.
    init(pinnedAgentID: String?, sources: [AgentDescriptor]) {
        let options = [Option(title: String(localized: "Automatic (by priority)"), agentID: nil)]
            + sources.map { Option(title: $0.displayName, agentID: $0.id) }
        self.options = options
        selectedIndex = pinnedAgentID.flatMap { pin in options.firstIndex { $0.agentID == pin } } ?? 0
    }
}

/// AppKit-free rules behind the Get Info panel's "Load" popup: which disc
/// or copy of a grouped game the launch boots.
struct GameInfoMediaMenu: Equatable {
    struct Option: Equatable {
        let title: String
        /// The path stored in the override; nil is the default choice.
        let path: String?
    }

    let options: [Option]
    let selectedIndex: Int

    /// One option per file, the default first-disc file marked and stored
    /// as nil so the override stays empty. A stored path that is no longer
    /// among the files selects the default, which is what launches then.
    init(choices: [GameMedia], defaultURL: URL, selectedPath: String?) {
        let options = choices.map { choice in
            let isDefault = choice.url == defaultURL
            return Option(
                title: isDefault ? String(localized: "\(choice.label) (default)") : choice.label,
                path: isDefault ? nil : choice.url.path
            )
        }
        self.options = options
        selectedIndex = selectedPath.flatMap { path in options.firstIndex { $0.path == path } }
            ?? options.firstIndex { $0.path == nil }
            ?? 0
    }

    /// Only grouped games have anything to choose.
    var isChoosable: Bool { options.count > 1 }
}

/// AppKit-free copy shown in the Get Info panel.
enum GameInfoText {
    /// Why copying cannot be turned off.
    static let needsLocalGames = String(localized: "The built-in player cannot open this platform's games on network drives, so they are always copied.")

    static func subtitle(for game: GameDefinition) -> String {
        [game.systemTitle, game.emulatorID, game.isManual ? String(localized: "added by hand") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Empty text, or the game's own title, clears the custom title.
    static func customTitleOverride(fromText text: String, ownTitle: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == ownTitle ? nil : trimmed
    }

    /// Empty text, or the title the game is shown as (what it sorts by
    /// anyway), clears the sort title, so the sort keeps following the
    /// title when that changes later.
    static func sortTitleOverride(fromText text: String, displayTitle: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == displayTitle ? nil : trimmed
    }

    /// Empty text clears the "match as" override.
    static func matchNameOverride(fromText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The text Find Match starts with (`TitleSearch.initialQuery`).
    static func matchSearchQuery(for game: GameDefinition, matchName: String?) -> String {
        TitleSearch.initialQuery(for: game, matchName: matchName)
    }

    /// The game's player count and what the info sources say about it, for
    /// the panel's description area.
    static func description(_ info: GameMetadata, players: Int?) -> String {
        let players = players.map { String(localized: "\($0) players") }
        return [players, info.summary].compactMap { $0 }.joined(separator: "\n\n")
    }

    static func genreHint(for game: GameDefinition) -> String {
        game.genre.map { String(localized: "Metadata: \($0)") } ?? String(localized: "Metadata: none")
    }

    static func detectedControllers(_ kinds: Set<ControllerKind>) -> String {
        guard !kinds.isEmpty else { return String(localized: "Detected: none") }
        let labels = kinds.map(\.label).sorted().joined(separator: ", ")
        return String(localized: "Detected: \(labels)")
    }

    /// Empty text brings back the usual words.
    static func marqueeOverride(fromText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Empty text clears the year override.
    static func yearOverride(fromText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// AppKit-free rules for the Get Info panel's per-game MAME device rows.
enum GameInfoDeviceMapping {
    /// The controller kinds that get a device row, in display order. Only
    /// arcade MAME games participate (software-list consoles carry their
    /// own machine-specific port tags), and only for the mapped kinds the
    /// game actually uses.
    static func kinds(for game: GameDefinition) -> [ControllerKind] {
        guard GameInfoPortOverrides.isAvailable(for: game) else { return [] }
        return MAMEMappingResolver.mappedKinds
            .intersection(game.controllerKinds)
            .sorted { $0.label < $1.label }
    }

    /// The assignment one edited row describes: nil when both fields are
    /// empty (the game inherits the system-wide assignment again). Anything
    /// else goes through the same pair validation as Preferences and throws
    /// its `PreferencesModel.ValidationError`.
    static func assignment(
        for kind: ControllerKind,
        player1Text: String,
        player2Text: String
    ) throws -> MAMEDeviceAssignment? {
        let p1 = player1Text.trimmingCharacters(in: .whitespacesAndNewlines)
        let p2 = player2Text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(p1.isEmpty && p2.isEmpty) else { return nil }

        // Preferences validates the pair per controller kind; route this
        // kind's pair through the shared draft.
        guard kind == .lightGun || kind == .fightPad || kind == .gamepad else { return nil }
        let draft = MAMEMappingDraft(
            pairs: [kind: MAMEMappingDraft.Pair(player1: p1, player2: p2)]
        )
        let config = try PreferencesModel.mameMappingsConfig(draft: draft, existing: nil)
        return config?.assignment(for: kind)
    }

    /// The game's mapping after one row was edited. Throws the shared
    /// validation error and leaves the stored mapping untouched when the
    /// pair is invalid.
    static func updated(
        _ mapping: MAMEGameMapping?,
        kind: ControllerKind,
        player1Text: String,
        player2Text: String
    ) throws -> MAMEGameMapping {
        let edited = try assignment(for: kind, player1Text: player1Text, player2Text: player2Text)
        var mapping = mapping ?? MAMEGameMapping()
        mapping.set(edited, for: kind)
        return mapping
    }
}

/// AppKit-free rules for Get Info's per-game MAME controls section.
enum GameInfoPortOverrides {
    /// Per-game port overrides apply to arcade MAME games: the ctrlr
    /// file's named system is the rom set, which software-list consoles
    /// (one machine, many titles) do not have per title.
    static func isAvailable(for game: GameDefinition) -> Bool {
        game.emulatorID == BackendID.mame && game.consoleKey == "arcade"
    }

    /// One line describing a game's port overrides.
    static func summary(_ ports: MAMEPortOverrides) -> String {
        guard !ports.isEmpty else {
            return String(localized: "No per-game overrides: every input uses the global controls.")
        }
        let names = ports.sorted.map(\.port)
        let count = String(localized: "\(names.count) ports overridden")
        return "\(count): \(names.joined(separator: ", "))"
    }
}
