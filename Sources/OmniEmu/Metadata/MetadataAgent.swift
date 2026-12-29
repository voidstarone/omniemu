import Foundation

/// One source of game artwork or information, in the manner of a Plex
/// agent. Agents are tried in the user's priority order; the first one
/// that has an answer wins.
///
/// Adding a source is one new type plus one line in
/// `MetadataAgentCatalog.standard`: the fetchers, the priority list, the
/// Preferences tab and the Get Info panel only ever see these protocols.
protocol MetadataAgent: Sendable {
    /// Stable identifier persisted in the config and in per-game pins.
    var id: String { get }
    var displayName: String { get }
    /// Console keys this source covers ("arcade", "ps2"); nil means every
    /// platform. Shown in Preferences, where the user can narrow it.
    var consoleKeys: [String]? { get }
    /// True when this source can be asked about the game.
    func supports(_ game: GameDefinition) -> Bool
}

/// An agent that knows where a game's images live. It only names URLs,
/// most likely first; the fetcher downloads the images. Asynchronous for
/// the sources that look a game up in a database first.
protocol ArtworkAgent: MetadataAgent {
    func artworkCandidates(for query: AgentQuery) async -> [ArtworkCandidate]
}

/// An artwork agent whose images ship with the game itself (a PS3 game's
/// icon). Browse Images always offers them, whatever the user's source
/// settings, since they are the game's own and cost no network.
protocol IncludedArtworkAgent: ArtworkAgent {}

/// An agent that can look up facts about a game.
protocol InfoAgent: MetadataAgent {
    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata>
}

/// What the Preferences tab and Get Info panel show for an agent.
struct AgentDescriptor: Equatable, Sendable {
    let id: String
    let displayName: String
    /// "Artwork", "Info" or both.
    let provides: [String]
    /// The platforms the source covers.
    let platforms: [ConsoleCatalog.Console]
    /// What signing in takes; nil for sources open to everyone.
    var account: AgentAccountRequirement? = nil

    /// The same source with its platforms under the names `names` has.
    func named(by names: ConsoleNames) -> AgentDescriptor {
        AgentDescriptor(
            id: id, displayName: displayName, provides: provides, platforms: platforms.map(names.naming), account: account
        )
    }
}

extension MetadataAgent {
    var descriptor: AgentDescriptor {
        let keys = consoleKeys
        return AgentDescriptor(
            id: id,
            displayName: displayName,
            provides: (self is ArtworkAgent ? [String(localized: "Artwork")] : []) + (self is InfoAgent ? [String(localized: "Info")] : []),
            platforms: ConsoleCatalog.all.filter { keys?.contains($0.key) ?? true },
            account: (self as? AccountAgent)?.account
        )
    }

    /// Default: the game's platform is one the source covers.
    func supports(_ game: GameDefinition) -> Bool {
        consoleKeys?.contains(game.consoleKey) ?? true
    }
}

enum ArtworkKind: String, Codable, Sendable {
    case snap, title, boxart, poster, flyer
    /// The icon a console shows in its menu (a PS3 game's ICON0).
    case icon
    /// A console menu's backdrop for the game (a PS3 game's PIC1).
    case background
    case boxBack, boxSpine
    /// Back, spine and front in one picture.
    case boxWrap

    var label: String {
        switch self {
        case .snap: return String(localized: "Screenshot")
        case .title: return String(localized: "Title screen")
        case .boxart: return String(localized: "Box art")
        case .poster: return String(localized: "Poster")
        case .flyer: return String(localized: "Flyer")
        case .icon: return String(localized: "Icon")
        case .background: return String(localized: "Background")
        case .boxBack: return String(localized: "Box back")
        case .boxSpine: return String(localized: "Box spine")
        case .boxWrap: return String(localized: "Wraparound box art")
        }
    }

    /// Which image becomes a game's artwork when it is downloaded: the
    /// packaging identifies the release best, the screens least. Kinds not
    /// listed never stand for a game.
    static let downloadPriority: [ArtworkKind] = [.boxart, .poster, .flyer, .title, .snap, .icon, .background]

    /// `items` reordered by their kind's place in `priority`; items of
    /// one kind keep their order (and so their agents' priority). Kinds
    /// not listed go last.
    static func ordered<Item>(_ items: [Item], by priority: [ArtworkKind], kind: (Item) -> ArtworkKind) -> [Item] {
        let rank = { (kind: ArtworkKind) in priority.firstIndex(of: kind) ?? priority.count }
        return items.enumerated()
            .sorted { (rank(kind($0.element)), $0.offset) < (rank(kind($1.element)), $1.offset) }
            .map(\.element)
    }
}

struct ArtworkCandidate: Equatable, Sendable {
    let kind: ArtworkKind
    let url: URL
    /// The market the image is from, where the source says.
    var region: String?
}

/// Outcome of asking one agent. `notFound` is permanent (do not ask
/// again); `failed` is worth retrying later.
enum AgentLookup<Value: Sendable>: Sendable {
    case found(Value)
    case notFound
    case failed(String)
}

/// The keys agents look a game up by. Built from the game; a per-game
/// "match as" override (Get Info) replaces them, the way Plex's Fix Match
/// does.
struct AgentQuery: Sendable {
    let game: GameDefinition
    /// Title spellings, most specific first.
    let titles: [String]
    /// MAME-style set names: the game's own, then its parent's.
    let setNames: [String]
    let serial: String?

    /// `matchedTitle` is the title of the entry `matchName` stands for, where
    /// that is known.
    init(game: GameDefinition, matchName: String? = nil, matchedTitle: String? = nil) {
        self.game = game
        let ownSetNames = [game.setName] + (game.cloneOf.map { [$0] } ?? [])
        let match = matchName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !match.isEmpty else {
            titles = [game.title, game.cloneOfTitle].compactMap { $0 }.filter { !ownSetNames.contains($0) }
            setNames = ownSetNames
            serial = game.serial
            return
        }
        // The override is whatever key the user knows: a disc serial, a
        // MAME set name or a title. Each agent picks the key it uses.
        // No source lists a game under its serial as a title.
        let matchedSerial = DiscSerial.fromAny(match)
        titles = [matchedSerial == nil ? match : matchedTitle ?? game.title]
        serial = matchedSerial ?? game.serial
        setNames = Self.looksLikeSetName(match) ? [match] : ownSetNames
    }

    private static func looksLikeSetName(_ text: String) -> Bool {
        text.wholeMatch(of: /[a-z0-9_]+/) != nil
    }
}

/// Facts an agent can supply. Every field is optional; merging takes each
/// field from the highest-priority agent that has it.
struct GameMetadata: Codable, Equatable, Sendable {
    var year: String?
    var publisher: String?
    var genre: String?
    var summary: String?
    var players: Int?

    var isEmpty: Bool {
        self == GameMetadata()
    }

    /// This value with its missing fields taken from `lower`.
    func filling(from lower: GameMetadata) -> GameMetadata {
        GameMetadata(
            year: year ?? lower.year,
            publisher: publisher ?? lower.publisher,
            genre: genre ?? lower.genre,
            summary: summary ?? lower.summary,
            players: players ?? lower.players
        )
    }

    /// Field-by-field merge of per-agent records, `priority` first to
    /// last. Records of agents not in `priority` (disabled or removed)
    /// are ignored.
    static func merged(records: [String: GameMetadata], priority: [String]) -> GameMetadata {
        priority.compactMap { records[$0] }.reduce(GameMetadata()) { $0.filling(from: $1) }
    }
}
