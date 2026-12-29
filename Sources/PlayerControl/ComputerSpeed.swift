/// How fast the processor of an emulated computer is. Many of its games run as
/// fast as they can, so it is also how fast those play. Raw values are kept in
/// the user's settings.
public enum ComputerSpeed: String, CaseIterable, Codable, Sendable {
    case automatic
    // From slow to fast.
    case i8086, i286, i386, i486, i486DX2, pentium, pentiumII, unlimited

    private static let steps = allCases.filter { $0 != .automatic }

    /// The next slower one; nil for the slowest. The automatic speed lies
    /// between a 486 and a Pentium.
    public var slower: ComputerSpeed? {
        guard self != .automatic else { return .i486DX2 }
        return Self.steps.last { $0.order < order }
    }

    public var faster: ComputerSpeed? {
        guard self != .automatic else { return .pentium }
        return Self.steps.first { $0.order > order }
    }

    private var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// How a core is told the speed of its computer.
public enum SpeedControl: String, CaseIterable, Sendable {
    public static let option = "--speed-control"

    case dosBoxPure = "dosbox-pure"

    public func coreOptions(for speed: ComputerSpeed) -> [String: String] {
        switch self {
        case .dosBoxPure:
            let (cycles, most) = Self.dosBoxCycles(speed)
            return ["dosbox_pure_cycles": cycles, "dosbox_pure_cycles_max": most]
        }
    }

    /// Instructions per millisecond, and the most the core may go up to where
    /// it decides by itself.
    private static func dosBoxCycles(_ speed: ComputerSpeed) -> (cycles: String, most: String) {
        switch speed {
        // The core's own choice has no limit, with which many games run too
        // fast on a Mac. This one is DOSBox Staging's.
        case .automatic: ("auto", "60000")
        case .i8086: ("315", "none")
        case .i286: ("2750", "none")
        case .i386: ("7800", "none")
        case .i486: ("13400", "none")
        case .i486DX2: ("26800", "none")
        case .pentium: ("77000", "none")
        case .pentiumII: ("200000", "none")
        case .unlimited: ("max", "none")
        }
    }
}
