import Foundation

/// Signing in to and out of the sources that need an account
/// (Preferences > Metadata Sources).
@MainActor
protocol MetadataAccounts: AnyObject {
    func isSignedIn(agentID: String) -> Bool
    /// The saved values that are not secret, to show in the form.
    func visibleCredentials(agentID: String) -> AgentCredentials
    /// Verifies the credentials with the service and keeps them if it
    /// accepts them.
    func signIn(agentID: String, credentials: AgentCredentials) async -> AgentSignInResult
    func signOut(agentID: String)
    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID
}

@MainActor
final class MetadataAccountsImpl: MetadataAccounts {
    private let agents: [String: AccountAgent]
    private let store: CredentialStore
    private var observers = ObserverRegistry<Void>()

    init(agents: [AccountAgent], store: CredentialStore) {
        self.agents = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.store = store
    }

    func isSignedIn(agentID: String) -> Bool {
        store.credentials(for: agentID) != nil
    }

    func visibleCredentials(agentID: String) -> AgentCredentials {
        guard let agent = agents[agentID], let saved = store.credentials(for: agentID) else { return [:] }
        let visible = Set(agent.account.fields.filter { !$0.isSecret }.map(\.id))
        return saved.filter { visible.contains($0.key) }
    }

    func signIn(agentID: String, credentials: AgentCredentials) async -> AgentSignInResult {
        guard let agent = agents[agentID] else { return .failed(String(localized: "Unknown source \(agentID).")) }
        let trimmed = credentials.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let missing = agent.account.fields.first(where: { trimmed[$0.id, default: ""].isEmpty }) {
            return .rejected(String(localized: "Enter the \(missing.label)."))
        }
        let result = await agent.verify(trimmed)
        guard result == .signedIn else { return result }
        do {
            try store.save(trimmed, for: agentID)
        } catch {
            return .failed(error.localizedDescription)
        }
        observers.notify(())
        return .signedIn
    }

    func signOut(agentID: String) {
        store.remove(for: agentID)
        observers.notify(())
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }
}
