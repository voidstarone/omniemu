import Foundation

/// AppKit-free rules behind the account panel of the Metadata Sources tab.
enum MetadataAccountPresentation {
    /// The panel's status line.
    static func status(signedIn: Bool, sourceName: String) -> String {
        signedIn
            ? "Signed in. \(sourceName) is asked about your games."
            : "Not signed in. \(sourceName) is skipped until you sign in."
    }

    /// What to say once a sign-in attempt ends.
    static func message(for result: AgentSignInResult) -> String {
        switch result {
        case .signedIn:
            return "Signed in. Games still missing details are looked up now."
        case .rejected(let reason):
            return reason
        case .failed(let reason):
            return "Could not reach the service: \(reason)"
        }
    }

    /// Sign In is offered once every field holds something.
    static func canSignIn(fields: [AgentAccountField], values: AgentCredentials) -> Bool {
        fields.allSatisfy { !(values[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The source column's text: the name, flagged while sign-in is due.
    static func sourceTitle(_ descriptor: AgentDescriptor, signedIn: Bool) -> String {
        descriptor.account != nil && !signedIn ? "\(descriptor.displayName) (sign-in needed)" : descriptor.displayName
    }
}
