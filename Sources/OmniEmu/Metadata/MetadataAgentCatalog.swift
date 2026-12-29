import Foundation

/// The user's choices about the metadata sources (Preferences > Metadata
/// Sources). The default value means: every source on, default priority,
/// every platform each source covers.
struct MetadataAgentSettings: Codable, Equatable, Sendable {
    /// Agent ids, highest priority first. Agents not listed follow in
    /// their default order.
    var order: [String] = []
    /// Agents switched off.
    var disabled: [String] = []
    /// Agent id -> console keys the agent is not used for. Exclusions
    /// rather than inclusions are stored, so a platform a later build
    /// adds to a source is on by default.
    var excludedPlatforms: [String: [String]] = [:]

    init(order: [String] = [], disabled: [String] = [], excludedPlatforms: [String: [String]] = [:]) {
        self.order = order
        self.disabled = disabled
        self.excludedPlatforms = excludedPlatforms
    }

    /// Lenient, like the rest of the config: a missing key is its default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        order = (try? container.decode([String].self, forKey: .order)) ?? []
        disabled = (try? container.decode([String].self, forKey: .disabled)) ?? []
        excludedPlatforms = (try? container.decode([String: [String]].self, forKey: .excludedPlatforms)) ?? [:]
    }
}

/// Every agent this build ships, in default priority order. The single
/// place a new source is registered.
struct MetadataAgentCatalog: Sendable {
    let agents: [MetadataAgent]

    /// Keyed lookups first: a set name or disc serial identifies a game
    /// exactly, where title matching (libretro) depends on spelling. The
    /// game's own files last: always there, but icons rather than covers.
    /// Title-matched info sources (IGDB, LaunchBox) follow the keyed
    /// ones: IGDB's curated data ahead of LaunchBox's community data.
    /// LaunchBox's images come after libretro's, for the games it lacks.
    /// `accountAgents` is empty in this build: no source needs a sign-in
    /// since IGDB moved behind OmniEmu's own service.
    static func standard(
        thumbnailSystems: [String: String] = [:],
        http: HTTPClient,
        sources: MetadataSourceServices
    ) -> MetadataAgentCatalog {
        MetadataAgentCatalog(agents: [
            SerialCoverAgent(),
            GameTDBAgent(database: sources.gameTDB),
            NintendoDiscCoverAgent(),
            ArcadeDatabaseAgent(http: http),
            IGDBAgent(client: sources.igdb),
            LibretroThumbnailsAgent(thumbnailSystems: thumbnailSystems),
            LaunchBoxAgent(database: sources.launchBox),
            GameMediaArtworkAgent(),
        ])
    }

    /// The agents that need the user to sign in.
    var accountAgents: [AccountAgent] {
        agents.compactMap { $0 as? AccountAgent }
    }

    /// The agents reading art that ships with the game, whatever the
    /// user's settings: Browse Images always offers their images.
    var includedArtworkAgents: [ArtworkAgent] {
        agents.compactMap { $0 as? IncludedArtworkAgent }
    }

    var descriptors: [AgentDescriptor] {
        agents.map(\.descriptor)
    }

    /// Ids of the enabled agents, highest priority first.
    func enabledIDs(_ settings: MetadataAgentSettings) -> [String] {
        AgentPriority.ordered(known: agents.map(\.id), preferred: settings.order)
            .filter { !settings.disabled.contains($0) }
    }

    /// The enabled artwork agents, highest priority first, each limited
    /// to the platforms the user left on.
    func artworkAgents(_ settings: MetadataAgentSettings) -> [ArtworkAgent] {
        enabled(settings).compactMap { agent in
            (agent as? ArtworkAgent).map {
                PlatformLimitedArtworkAgent(base: $0, excluded: Set(settings.excludedPlatforms[agent.id] ?? []))
            }
        }
    }

    /// The enabled info agents, likewise.
    func infoAgents(_ settings: MetadataAgentSettings) -> [InfoAgent] {
        enabled(settings).compactMap { agent in
            (agent as? InfoAgent).map {
                PlatformLimitedInfoAgent(base: $0, excluded: Set(settings.excludedPlatforms[agent.id] ?? []))
            }
        }
    }

    private func enabled(_ settings: MetadataAgentSettings) -> [MetadataAgent] {
        let byID = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return enabledIDs(settings).compactMap { byID[$0] }
    }
}

/// Pure ordering rule behind the priority list.
enum AgentPriority {
    /// `preferred` order first (ids this build does not know dropped),
    /// then the agents it does not mention in their default order, so a
    /// source added in a later build appears without a config edit.
    static func ordered(known: [String], preferred: [String]) -> [String] {
        var seen = Set<String>()
        let listed = preferred.filter { known.contains($0) && seen.insert($0).inserted }
        return listed + known.filter { !seen.contains($0) }
    }
}

/// An artwork agent minus the platforms the user switched off for it.
struct PlatformLimitedArtworkAgent: ArtworkAgent {
    let base: ArtworkAgent
    let excluded: Set<String>

    var id: String { base.id }
    var displayName: String { base.displayName }
    var consoleKeys: [String]? { base.consoleKeys }

    func supports(_ game: GameDefinition) -> Bool {
        !excluded.contains(game.consoleKey) && base.supports(game)
    }

    func artworkCandidates(for query: AgentQuery) async -> [ArtworkCandidate] {
        supports(query.game) ? await base.artworkCandidates(for: query) : []
    }
}

/// An info agent minus the platforms the user switched off for it.
struct PlatformLimitedInfoAgent: InfoAgent {
    let base: InfoAgent
    let excluded: Set<String>

    var id: String { base.id }
    var displayName: String { base.displayName }
    var consoleKeys: [String]? { base.consoleKeys }

    func supports(_ game: GameDefinition) -> Bool {
        !excluded.contains(game.consoleKey) && base.supports(game)
    }

    func info(for query: AgentQuery) async -> AgentLookup<GameMetadata> {
        supports(query.game) ? await base.info(for: query) : .notFound
    }
}

/// Which artwork agents serve one game: the game's pinned agent alone
/// when the pin names an enabled agent that covers the game, otherwise
/// every covering agent in priority order.
enum ArtworkAgentSelection {
    static func agents(for request: ArtworkRequest, from prioritized: [ArtworkAgent]) -> [ArtworkAgent] {
        let covering = prioritized.filter { $0.supports(request.game) }
        if let pin = request.pinnedAgentID, let pinned = covering.first(where: { $0.id == pin }) {
            return [pinned]
        }
        return covering
    }
}
