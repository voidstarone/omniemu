import Foundation

/// One value a source's sign-in asks for ("Client ID").
struct AgentAccountField: Equatable, Sendable {
    let id: String
    let label: String
    /// Typed into a secure field and never shown again once saved.
    let isSecret: Bool
}

/// What signing in to a source takes, as Preferences shows it.
struct AgentAccountRequirement: Equatable, Sendable {
    let fields: [AgentAccountField]
    /// How to get the values, in a sentence or two.
    let instructions: String
    /// Where the values are issued.
    let signUpURL: URL?
}

/// Field id -> value.
typealias AgentCredentials = [String: String]

enum AgentSignInResult: Equatable, Sendable {
    case signedIn
    /// The service answered and said no.
    case rejected(String)
    /// The service could not be asked (offline, server error, ...).
    case failed(String)
}

/// A source that is only used once the user signs in to it.
protocol AccountAgent: MetadataAgent {
    var account: AgentAccountRequirement { get }
    /// Asks the service whether the credentials work. Does not store them.
    func verify(_ credentials: AgentCredentials) async -> AgentSignInResult
}
