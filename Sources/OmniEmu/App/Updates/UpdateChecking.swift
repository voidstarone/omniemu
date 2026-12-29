import Foundation

/// Finds and installs new versions of OmniEmu.
@MainActor
protocol UpdateChecking: AnyObject {
    /// Whether `check` would do anything now.
    var canCheck: Bool { get }
    /// An update was found at a moment the user was not to be interrupted.
    var isUpdateWaiting: Bool { get }
    /// Begins checking on a schedule, as the user's settings have it.
    func start(respecting activity: PlayActivity)
    /// Looks for an update at the user's request, and shows what it finds.
    func check()
}

/// How much OmniEmu does about updates by itself.
@MainActor
protocol UpdatePreferences: AnyObject {
    var checksAutomatically: Bool { get set }
    /// Downloads updates, and installs them when OmniEmu quits.
    var installsAutomatically: Bool { get set }
}

/// What the user is doing, which an update must not break into.
@MainActor
protocol PlayActivity: AnyObject {
    /// A game is running, or cabinet mode is on the screen.
    var isPlaying: Bool { get }
    /// Runs the work at once, or after the running game.
    func whenNoGameRuns(_ work: @escaping () -> Void)
}
