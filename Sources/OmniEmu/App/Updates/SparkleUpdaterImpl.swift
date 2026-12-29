import Foundation
import Sparkle

/// Updates OmniEmu with Sparkle, which reads the list of releases named in
/// Info.plist and installs only what is signed with OmniEmu's own key.
@MainActor
final class SparkleUpdaterImpl: NSObject, UpdateChecking, UpdatePreferences {
    private let courtesy: UpdateCourtesy
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
    )
    private var updater: SPUUpdater { controller.updater }

    /// Nil for a build that does not say where its updates are: only
    /// Scripts/release.sh makes ones that do.
    init?(infoDictionary: [String: Any], courtesy: UpdateCourtesy) {
        guard Self.hasFeed(infoDictionary) else { return nil }
        self.courtesy = courtesy
        super.init()
    }

    static func hasFeed(_ infoDictionary: [String: Any]) -> Bool {
        (infoDictionary["SUFeedURL"] as? String).flatMap(URL.init(string:))?.scheme == "https"
    }

    var canCheck: Bool { updater.canCheckForUpdates }
    var isUpdateWaiting: Bool { courtesy.isUpdateWaiting }

    func start(respecting activity: PlayActivity) {
        courtesy.activity = activity
        controller.startUpdater()
    }

    func check() { updater.checkForUpdates() }

    var checksAutomatically: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    var installsAutomatically: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue }
    }
}

extension SparkleUpdaterImpl: SPUUpdaterDelegate {
    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        courtesy.relaunch(installHandler)
        return true
    }
}

extension SparkleUpdaterImpl: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        courtesy.mayInterrupt
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { courtesy.updateHeldBack() }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        courtesy.updateSeen()
    }

    func standardUserDriverWillFinishUpdateSession() {
        courtesy.updateSeen()
    }
}
