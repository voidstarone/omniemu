import Foundation

/// How long the copies of games on network drives stay on this Mac.
enum LocalGameRetention: String, Codable, CaseIterable, Sendable {
    case untilQuit
    case upTo25GB, upTo50GB, upTo100GB, upTo250GB
    /// Until the disk needs the space for another copy.
    case whileRoom

    /// What all copies together may take, in bytes; nil without a limit.
    var limit: Int64? {
        switch self {
        case .untilQuit, .whileRoom: nil
        case .upTo25GB: 25_000_000_000
        case .upTo50GB: 50_000_000_000
        case .upTo100GB: 100_000_000_000
        case .upTo250GB: 250_000_000_000
        }
    }

    var outlivesApp: Bool { self != .untilQuit }

    var title: String {
        if let limit { return String(localized: "Up to \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file))") }
        return outlivesApp ? String(localized: "Until space runs low") : String(localized: "Until OmniEmu quits")
    }
}

/// What the user wants done with games on network drives, whatever their
/// platform.
struct LocalGameSettings: Codable, Equatable, Sendable {
    /// Every game is copied to be played. Get Info can say otherwise for
    /// single games.
    var copiesAll = false
    var retention = LocalGameRetention.untilQuit

    init(copiesAll: Bool = false, retention: LocalGameRetention = .untilQuit) {
        self.copiesAll = copiesAll
        self.retention = retention
    }

    /// A choice this build does not know falls back by itself.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        copiesAll = (try? container.decodeIfPresent(Bool.self, forKey: .copiesAll)) ?? false
        retention = (try? container.decodeIfPresent(LocalGameRetention.self, forKey: .retention)) ?? .untilQuit
    }
}
