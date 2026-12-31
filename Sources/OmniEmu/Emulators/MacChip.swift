import Foundation

/// The Mac's processor, as far as it tells how fast emulators run.
struct MacChip: Equatable, Sendable {
    /// "Apple M2 Pro"; nil when the Mac does not say.
    let name: String?

    static func live() -> MacChip {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return MacChip(name: nil) }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return MacChip(name: nil) }
        return MacChip(name: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    /// The generation, and one more for the larger chips of each, whose
    /// graphics and extra cores the latest consoles need. 0 for all but
    /// Apple's M chips.
    var strength: Int {
        guard let match = name?.firstMatch(of: /Apple M(\d+)( Pro| Max| Ultra)?/), let generation = Int(match.1) else { return 0 }
        return generation + (match.2 == nil ? 0 : 1)
    }

    /// A rough estimate: nobody measured every game on every Mac.
    func speed(for demand: CoreDemand) -> ExpectedSpeed {
        switch demand {
        case .light: .full
        case .heavy: strength >= 3 ? .full : strength >= 1 ? .mostlyFull : .slow
        case .extreme: strength >= 5 ? .mostlyFull : .slow
        case .varied: .varied
        }
    }
}

enum ExpectedSpeed: Sendable {
    case full, mostlyFull, slow, varied
}
