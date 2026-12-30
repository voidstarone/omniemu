import Foundation

/// MAME device indices as the Preferences controls hold them: raw text
/// per player, keyed by controller kind so two kinds can never be
/// transposed at a call site. Validated by
/// `PreferencesModel.mameMappingsConfig(draft:existing:)`.
struct MAMEMappingDraft: Equatable {
    /// The two player entries of one controller kind, unvalidated.
    struct Pair: Equatable {
        var player1: String
        var player2: String

        init(player1: String = "", player2: String = "") {
            self.player1 = player1
            self.player2 = player2
        }

        /// Both entries with surrounding whitespace removed.
        var trimmed: Pair {
            Pair(
                player1: player1.trimmingCharacters(in: .whitespacesAndNewlines),
                player2: player2.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        /// True when both entries are blank (the pair was not edited).
        var isBlank: Bool {
            let pair = trimmed
            return pair.player1.isEmpty && pair.player2.isEmpty
        }
    }

    /// Entries per mapped controller kind; a missing kind reads as blank.
    var pairs: [ControllerKind: Pair]

    init(pairs: [ControllerKind: Pair] = [:]) {
        self.pairs = pairs
    }

    func pair(for kind: ControllerKind) -> Pair {
        pairs[kind] ?? Pair()
    }

    /// True when no entry holds any text.
    var isBlank: Bool {
        pairs.values.allSatisfy(\.isBlank)
    }
}

/// What the Directories tab edits: both paths already tilde-expanded.
struct DirectoriesDraft: Equatable {
    var supportPath: String
    var cachePath: String
    var localGames = LocalGameSettings()
}

/// What the Features tab edits, as its controls hold it. Text values are
/// unvalidated; `PreferencesConfigBuilder` runs them through the
/// `PreferencesModel` rules.
struct FeaturesDraft: Equatable {
    var recoilEnabled: Bool
    var recoilHost: String
    var recoilPort: String
    var sindenEnabled: Bool
    var sindenThickness: String
    var cabinetScreen: String
    var downloadArtwork: Bool
    var pinSystemCursor: Bool
    var gunDaemonEnabled: Bool
    var gunCursorEnabled: Bool
    /// Fight stick and gamepad joystick entries.
    var mameMappings: MAMEMappingDraft
    /// Global MAME port override rows as edited, validated on save; nil
    /// keeps the saved overrides.
    var mamePorts: MAMEPortOverrideRows? = nil
    /// Empty for a usual coin of the currency.
    var coinPrice = ""
    /// Nil for the currency the Mac is set to.
    var coinCurrency: String? = nil
}

/// What the Appearance tab edits.
struct AppearanceDraft: Equatable {
    var appearanceMode: AppearanceMode
    /// Console and year lines under grid titles.
    var gameTileCaptions: GameTileCaptions
    /// A double-click launches a game instead of a click opening its page.
    var launchesGamesDirectly: Bool
    /// The cover on a game's page is a box that can be turned round.
    var showsBoxesIn3D: Bool
    /// `SidebarFilter` ids unchecked in the tab.
    var hiddenSidebarFilterIDs: [String]
    /// Whose console names to show; nil follows the Mac's region.
    var consoleNameRegion: ConsoleNameRegion?
}

/// What the Cabinet tab edits.
struct CabinetDraft: Equatable {
    /// `ControlChoice` ids unchecked in the tab. Hidden rather than shown
    /// ids are stored so controllers added in later builds appear by
    /// default.
    var hiddenControlChoiceIDs: [String] = []
}
