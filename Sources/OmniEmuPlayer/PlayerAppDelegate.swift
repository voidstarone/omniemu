import AppKit
import LibretroPlayerLib

/// Runs the player without a window or a place in the Dock: OmniEmu shows
/// the game. Turns every way of ending into one that saves first.
@MainActor
final class PlayerAppDelegate: NSObject, NSApplicationDelegate {
    private let player: GamePlayer
    private let app: NSApplication
    private let process: ProcessInfo
    /// Carries out what the player is told, and returns when whoever tells
    /// it is gone.
    private let listen: @MainActor () async -> Void
    /// Called once the game has ended and is saved.
    private let onEnd: @MainActor () -> Void
    private var quitSignals: QuitSignals?
    private var activity: (any NSObjectProtocol)?
    private var listening: Task<Void, Never>?

    init(
        player: GamePlayer, app: NSApplication, process: ProcessInfo, onEnd: @escaping @MainActor () -> Void = {},
        listen: @escaping @MainActor () async -> Void
    ) {
        self.player = player
        self.app = app
        self.process = process
        self.listen = listen
        self.onEnd = onEnd
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitSignals = QuitSignals(app: app)
        // macOS slows apps down that are not in front.
        activity = process.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Playing a game")
        player.onQuit = { [app] in app.terminate(nil) }
        player.start()
        listening = Task { [listen, app] in
            await listen()
            app.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        player.stopOrFail()
        onEnd()
    }
}
