import Foundation

/// What one info agent returned for one game. An empty `metadata` records
/// "this agent does not know the game", so it is not asked again.
struct FetchedMetadataRecord: Equatable, Sendable {
    let gameID: String
    let agentID: String
    let metadata: GameMetadata
}

/// Keeps every info agent's answer per game, separately, the way Plex
/// keeps each agent's bundle: changing the priority order re-merges what
/// is stored without asking the network again.
@MainActor
final class FetchedMetadataStore {
    /// Game id -> agent id -> that agent's answer.
    private typealias Records = [String: [String: GameMetadata]]

    private let file: JSONFileStore<Records>
    private var records: Records
    /// Enabled agent ids, highest priority first.
    private var agentPriority: [String] = []
    private var observers = ObserverRegistry<Void>()

    init(paths: AppPaths, fs: FileSystem) {
        file = JSONFileStore<Records>(fileURL: paths.fetchedMetadataFile, fs: fs, label: "FetchedMetadataStore")
        records = file.load() ?? [:]
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }

    func setAgentPriority(_ agentIDs: [String]) {
        guard agentIDs != agentPriority else { return }
        agentPriority = agentIDs
        observers.notify(())
    }

    /// The game's metadata, each field from the highest-priority agent
    /// that has it.
    func metadata(for gameID: String) -> GameMetadata {
        guard let perAgent = records[gameID] else { return GameMetadata() }
        return GameMetadata.merged(records: perAgent, priority: agentPriority)
    }

    /// Agents that already answered for the game (found or not).
    func answeredAgentIDs(for gameID: String) -> Set<String> {
        Set(records[gameID]?.keys.map { $0 } ?? [])
    }

    /// Agents that know the game.
    func foundAgentIDs(for gameID: String) -> Set<String> {
        Set((records[gameID] ?? [:]).filter { !$0.value.isEmpty }.keys)
    }

    func record(_ batch: [FetchedMetadataRecord]) {
        guard !batch.isEmpty else { return }
        for entry in batch {
            records[entry.gameID, default: [:]][entry.agentID] = entry.metadata
        }
        file.save(records)
        observers.notify(())
    }
}

extension FetchedMetadataStore: GameDataCarrying {
    func carry(_ moves: [GameDataMove]) {
        guard records.carry(moves) else { return }
        file.save(records)
        observers.notify(())
    }
}
