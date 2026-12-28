import Foundation

/// One image a source has for a game, offered in the Get Info chooser.
struct ArtworkOption: Equatable, Sendable {
    let sourceName: String
    let kind: ArtworkKind
    let data: Data

    var caption: String {
        "\(kind.label) · \(sourceName)"
    }
}

/// Collects every image the enabled artwork agents have for one game, the
/// way Plex lists the posters of all its agents. Unlike the fetcher it
/// does not stop at the first hit and ignores the game's pinned source.
/// The art that ships with the game comes first and always, even from a
/// source the user switched off: it is the game's own and local.
struct ArtworkGallery: Sendable {
    let agents: [ArtworkAgent]
    let http: HTTPClient
    let includedArt: [ArtworkAgent]

    init(agents: [ArtworkAgent], http: HTTPClient, includedArt: [ArtworkAgent] = []) {
        self.agents = agents
        self.http = http
        self.includedArt = includedArt
    }

    /// Included art first, then the enabled agents in priority order,
    /// each agent once.
    private var searchOrder: [ArtworkAgent] {
        let includedIDs = Set(includedArt.map(\.id))
        return includedArt + agents.filter { !includedIDs.contains($0.id) }
    }

    /// Yields the images as they are found, highest-priority source
    /// first; identical images are offered once. Ending the iteration
    /// stops the search. `kinds` limits what is looked for; nil is everything.
    func options(for request: ArtworkRequest, kinds: Set<ArtworkKind>? = nil) -> AsyncStream<ArtworkOption> {
        AsyncStream { continuation in
            let search = Task {
                let query = AgentQuery(game: request.game, matchName: request.matchName)
                var seen = Set<Data>()
                for agent in searchOrder where agent.supports(request.game) {
                    for candidate in agent.artworkCandidates(for: query) where kinds?.contains(candidate.kind) ?? true {
                        guard !Task.isCancelled else { break }
                        guard case .ok(let data) = await http.get(candidate.url),
                              ImageFormat.detect(data) != nil,
                              seen.insert(data).inserted else { continue }
                        continuation.yield(ArtworkOption(sourceName: agent.displayName, kind: candidate.kind, data: data))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in search.cancel() }
        }
    }
}
