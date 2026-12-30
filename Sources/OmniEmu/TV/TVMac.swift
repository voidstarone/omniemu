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

    /// With the name from System Settings, and an id made on first use.
    init(defaults: UserDefaults, name: String?) {
        id = defaults.string(forKey: Self.idKey) ?? {
            let new = UUID().uuidString
            defaults.set(new, forKey: Self.idKey)
            return new
        }()
        self.name = name ?? "Mac"
    }
}
