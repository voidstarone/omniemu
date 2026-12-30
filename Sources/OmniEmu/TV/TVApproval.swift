import AppKit
import CryptoKit

/// Which TVs may see the library and start games.
@MainActor
protocol TVApproving: AnyObject {
    func isApproved(_ key: String) -> Bool
    /// Has the user decide, unless they are deciding already. The answer
    /// shows in `isApproved` and `isRefused`.
    func ask(for key: String)
    /// The user said no since OmniEmu was opened.
    func isRefused(_ key: String) -> Bool
}

/// Puts the question to the user.
@MainActor
protocol TVApprovalPrompting: AnyObject {
    /// - Parameter code: what the TV shows too.
    func ask(code: String) async -> Bool
}

@MainActor
final class TVApprovalImpl: TVApproving {
    private static let defaultsKey = "ApprovedTVs"
    /// The TV app makes 32 digits.
    private static let shortestKey = 32

    private let defaults: UserDefaults
    private let prompt: TVApprovalPrompting
    private var refused: Set<String> = []
    private var isAsking = false

    init(defaults: UserDefaults, prompt: TVApprovalPrompting) {
        self.defaults = defaults
        self.prompt = prompt
    }

    func isApproved(_ key: String) -> Bool { approved.contains(Self.digest(key)) }
    func isRefused(_ key: String) -> Bool { refused.contains(Self.digest(key)) }

    func ask(for key: String) {
        let digest = Self.digest(key)
        guard key.count >= Self.shortestKey, !isAsking, !approved.contains(digest), !refused.contains(digest) else { return }
        isAsking = true
        Task {
            if await prompt.ask(code: Self.code(of: key)) {
                defaults.set(approved + [digest], forKey: Self.defaultsKey)
            } else {
                refused.insert(digest)
            }
            isAsking = false
        }
    }

    /// Four digits, which the TV works out the same way.
    static func code(of key: String) -> String {
        String(format: "%04d", (Int(key.prefix(6), radix: 16) ?? 0) % 10_000)
    }

    /// The keys themselves are not kept.
    private static func digest(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var approved: [String] { defaults.stringArray(forKey: Self.defaultsKey) ?? [] }
}

@MainActor
final class TVApprovalPromptImpl: TVApprovalPrompting {
    private let showWindow: @MainActor () -> NSWindow?
    private let app: NSApplication

    /// - Parameter showWindow: brings the library up to ask in.
    init(app: NSApplication, showWindow: @escaping @MainActor () -> NSWindow?) {
        self.app = app
        self.showWindow = showWindow
    }

    func ask(code: String) async -> Bool {
        guard let window = showWindow() else { return false }
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow a TV to show your games?")
        alert.informativeText = String(localized: "It can list your library and start games on this Mac. Allow it only if the TV shows the code \(code).")
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Don’t Allow"))
        app.requestUserAttention(.criticalRequest)
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
