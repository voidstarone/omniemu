import Foundation

/// Keeps updates out of the way of a game.
@MainActor
final class UpdateCourtesy {
    /// Held weakly: the app delegate, which owns what owns this.
    weak var activity: PlayActivity?
    private(set) var isUpdateWaiting = false

    /// Whether an update found on schedule may show its window now.
    var mayInterrupt: Bool { activity?.isPlaying != true }

    func updateHeldBack() { isUpdateWaiting = true }
    func updateSeen() { isUpdateWaiting = false }

    /// Restarts OmniEmu for an update once no game runs, which would end
    /// along with it.
    func relaunch(_ relaunch: @escaping () -> Void) {
        guard let activity else { return relaunch() }
        activity.whenNoGameRuns(relaunch)
    }
}
