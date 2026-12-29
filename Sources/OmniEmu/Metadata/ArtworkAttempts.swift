import Foundation

/// Every image to try for a game, in order: box art from any agent before
/// other kinds of image (`ArtworkKind.downloadPriority`), and within a kind
/// the agents' own order. An agent is asked only once the ones before it
/// had no box art that worked, so a cover found early never waits for a
/// later source's database.
struct ArtworkAttempts: AsyncSequence {
    typealias Element = (agent: ArtworkAgent, candidate: ArtworkCandidate)

    /// The agents to ask, highest priority first.
    let agents: [ArtworkAgent]
    let query: AgentQuery

    func makeAsyncIterator() -> Iterator {
        Iterator(unasked: agents[...], query: query)
    }

    struct Iterator: AsyncIteratorProtocol {
        fileprivate var unasked: ArraySlice<ArtworkAgent>
        fileprivate let query: AgentQuery
        /// Ready to be tried: the first kind's images, then the others.
        private var ready: [Element] = []
        /// Images of the other kinds, kept until every agent was asked.
        private var later: [Element] = []

        fileprivate init(unasked: ArraySlice<ArtworkAgent>, query: AgentQuery) {
            self.unasked = unasked
            self.query = query
        }

        mutating func next() async -> Element? {
            while ready.isEmpty {
                if let agent = unasked.popFirst() {
                    let found = await agent.artworkCandidates(for: query).map { (agent: agent, candidate: $0) }
                    let first = ArtworkKind.downloadPriority.first
                    ready = found.filter { $0.candidate.kind == first }
                    later += found.filter { $0.candidate.kind != first && ArtworkKind.downloadPriority.contains($0.candidate.kind) }
                } else if later.isEmpty {
                    return nil
                } else {
                    ready = ArtworkKind.ordered(later, by: ArtworkKind.downloadPriority, kind: \.candidate.kind)
                    later = []
                }
            }
            return ready.removeFirst()
        }
    }
}
