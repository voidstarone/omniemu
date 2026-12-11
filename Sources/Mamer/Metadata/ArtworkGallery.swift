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
struct ArtworkGallery: Sendable {
    let agents: [ArtworkAgent]
    let http: HTTPClient

    /// Yields the images as they are found, highest-priority source
    /// first; identical images are offered once. Ending the iteration
    /// stops the search.
    func options(for request: ArtworkRequest) -> AsyncStream<ArtworkOption> {
        AsyncStream { continuation in
            let search = Task {
                let query = AgentQuery(game: request.game, matchName: request.matchName)
                var seen = Set<Data>()
                for agent in agents where agent.supports(request.game) {
                    for candidate in agent.artworkCandidates(for: query) {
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
