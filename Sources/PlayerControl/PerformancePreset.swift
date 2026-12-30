/// How a core shares the Mac's power out between speed and looks. Raw values
/// are kept in the user's settings.
public enum PerformancePreset: String, CaseIterable, Codable, Sendable {
    // From fast to beautiful.
    case performance, balanced, quality
}

/// What the presets mean to one core. Cores that are light on any Mac, or have
/// nothing to choose, have none.
public struct PerformanceTuning: Hashable, Sendable {
    /// When a core looks at the options its presets change.
    public enum Effect: String, Codable, Sendable {
        case atOnce, atNextStart
    }

    public static let option = "--performance"

    /// What the player's command line calls it.
    public let name: String
    public let effect: Effect
    /// Every option a preset changes, as `balanced` has it.
    private var balanced: [String: String]
    /// What the other presets have different.
    private let changes: [PerformancePreset: [String: String]]

    init(
        _ name: String, effect: Effect, balanced: [String: String], performance: [String: String]? = nil,
        quality: [String: String]? = nil
    ) {
        self.name = name
        self.effect = effect
        self.balanced = balanced
        changes = [.performance: performance, .quality: quality].compactMapValues { $0 }
        // Without its usual value an option would stay as a preset left it.
        assert(changes.values.allSatisfy { Set($0.keys).isSubset(of: balanced.keys) }, name)
    }

    /// Those that make a difference to the core.
    public var presets: [PerformancePreset] { PerformancePreset.allCases.filter { $0 == .balanced || changes[$0] != nil } }

    /// `preset`, or the usual one where the core does not have it.
    public func offered(_ preset: PerformancePreset) -> PerformancePreset { presets.contains(preset) ? preset : .balanced }

    /// Names every option, so that each preset undoes the one before it.
    public func coreOptions(for preset: PerformancePreset) -> [String: String] {
        balanced.merging((changes[preset] ?? [:]).filter { balanced[$0.key] != nil }) { $1 }
    }

    /// The same without the options in `needed`, which a game cannot do
    /// without.
    public func sparing(_ needed: some Sequence<String>) -> PerformanceTuning {
        var tuning = self
        needed.forEach { tuning.balanced[$0] = nil }
        return tuning
    }
}

/// The presets of the game that runs, for its window.
public struct PerformanceChoice: Codable, Equatable, Sendable {
    public var preset: PerformancePreset
    /// Those to choose from.
    public var presets: [PerformancePreset]
    public var effect: PerformanceTuning.Effect

    public init(preset: PerformancePreset, presets: [PerformancePreset], effect: PerformanceTuning.Effect) {
        self.preset = preset
        self.presets = presets
        self.effect = effect
    }
}
