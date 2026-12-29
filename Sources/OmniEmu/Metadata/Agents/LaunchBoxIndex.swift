import Foundation

/// LaunchBox's games by console and title. A game known under several names
/// is kept once.
struct LaunchBoxIndex: Codable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case names, entries
    }

    /// Lookup key -> database id.
    private let names: [String: String]
    /// By database id.
    private let entries: [String: LaunchBoxEntry]

    init(names: [String: String], entries: [String: LaunchBoxEntry]) {
        self.names = names
        self.entries = entries
    }

    /// Also reads the older form, a plain table of entries by lookup key, so
    /// that one still answers until it is rebuilt.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.names) {
            names = try container.decode([String: String].self, forKey: .names)
            entries = try container.decode([String: LaunchBoxEntry].self, forKey: .entries)
        } else {
            entries = try [String: LaunchBoxEntry](from: decoder)
            names = Dictionary(uniqueKeysWithValues: entries.keys.map { ($0, $0) })
        }
    }

    /// How many names there are.
    var count: Int { names.count }
    var isEmpty: Bool { names.isEmpty }

    static func key(consoleKey: String, title: String) -> String {
        "\(consoleKey)|\(MetadataTitleKey.make(title))"
    }

    subscript(consoleKey consoleKey: String, title title: String) -> LaunchBoxEntry? {
        names[Self.key(consoleKey: consoleKey, title: title)].flatMap { entries[$0] }
    }
}
