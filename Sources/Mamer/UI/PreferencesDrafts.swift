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
    /// JOYCODE entries for the virtual gun sticks. Not a controller kind
    /// of its own: the sticks belong to the light guns.
    var gunSticks: Pair

    init(pairs: [ControllerKind: Pair] = [:], gunSticks: Pair = Pair()) {
        self.pairs = pairs
        self.gunSticks = gunSticks
    }

    func pair(for kind: ControllerKind) -> Pair {
        pairs[kind] ?? Pair()
    }

    /// True when no entry holds any text.
    var isBlank: Bool {
        gunSticks.isBlank && pairs.values.allSatisfy(\.isBlank)
    }

    /// Combines the entries two tabs edit. `other` wins for a kind both
    /// carry, and its gun sticks win unless they are blank.
    func merging(_ other: MAMEMappingDraft) -> MAMEMappingDraft {
        MAMEMappingDraft(
            pairs: pairs.merging(other.pairs) { _, theirs in theirs },
            gunSticks: other.gunSticks.isBlank ? gunSticks : other.gunSticks
        )
    }
}

/// What the Directories tab edits: both paths already tilde-expanded.
struct DirectoriesDraft: Equatable {
    var supportPath: String
    var cachePath: String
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
    /// Console and year lines under grid titles.
    var gameTileCaptions: GameTileCaptions
    /// Fight stick and gamepad joystick entries.
    var mameMappings: MAMEMappingDraft
}

/// What the Cabinet tab edits.
struct CabinetDraft: Equatable {
    /// `ControlChoice` ids unchecked in the tab. Hidden rather than shown
    /// ids are stored so controllers added in later builds appear by
    /// default.
    var hiddenControlChoiceIDs: [String] = []
}

/// What the Controllers tab edits.
struct ControllersDraft: Equatable {
    /// Light gun and gun stick entries.
    var mameMappings: MAMEMappingDraft
    var reaperBindings: ReaperBindingConfig?
    /// Global MAME port override rows as edited, validated on save; nil
    /// keeps the saved overrides.
    var mamePorts: MAMEPortOverrideRows? = nil
}
