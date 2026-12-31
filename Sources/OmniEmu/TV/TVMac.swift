import Foundation

/// This Mac as TVs see it, in case there are several.
struct TVMac: Equatable, Sendable {
    /// The TV app asks for this version of what goes between them.
    static let format = "1"
    private static let nameLimit = 60

    /// Stays the same on every network, and over Wi-Fi and Ethernet.
    let id: String
    let name: String

    /// What answers the call of a TV.
    var announcement: String { TVLines.text([["OmniEmu!", Self.format, id, String(name.prefix(Self.nameLimit))]]) }
}

extension TVMac {
    private static let idKey = "TVMacID"

    /// With an id made on first use.
    init(defaults: UserDefaults, name: TVMacName) {
        id = defaults.string(forKey: Self.idKey) ?? {
            let new = UUID().uuidString
            defaults.set(new, forKey: Self.idKey)
            return new
        }()
        self.name = name.text
    }
}

/// What tells this Mac from others in a TV's list.
struct TVMacName: Equatable, Sendable {
    /// From System Settings.
    let computer: String?
    /// The full name of the user who runs OmniEmu.
    let owner: String
    /// Such as "Apple M5 Max".
    let chip: String?

    /// The computer's name if somebody gave it one. macOS calls every new Mac by its model
    /// and numbers those that meet, so then its owner and chip are told too.
    var text: String {
        let computer = computer ?? "Mac"
        guard let match = computer.wholeMatch(of: /(i?Mac(?:Book)?(?: (?:Air|Pro|mini|Studio|Neo))?)(?: \(\d+\))?/.ignoresCase()) else { return computer }
        let model = String(match.1)
        let chip = chip.map { $0.hasPrefix("Apple ") ? String($0.dropFirst("Apple ".count)) : $0 }
        let machine = chip.map { "\(model) (\($0))" } ?? model
        return owner.isEmpty ? machine : "\(owner) · \(machine)"
    }
}

extension TVMacName {
    static func live() -> TVMacName {
        TVMacName(computer: Host.current().localizedName, owner: NSFullUserName(), chip: chipName())
    }

    private static func chipName() -> String? {
        let key = "machdep.cpu.brand_string"
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
