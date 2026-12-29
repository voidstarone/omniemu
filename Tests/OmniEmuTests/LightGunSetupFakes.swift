@testable import OmniEmu

@MainActor
final class FakeGunDetector: ConnectedGunDetecting {
    var connected = false
    func isGunConnected() -> Bool { connected }
}

@MainActor
final class FakeInputMonitoring: InputMonitoringPermission {
    var access: InputMonitoringAccess = .notDetermined
    /// What the user answers when the prompt shows.
    var answer: InputMonitoringAccess = .granted
    private(set) var requestCount = 0

    func request() {
        requestCount += 1
        if access == .notDetermined { access = answer }
    }
}

@MainActor
final class FakeGunDriver: GunDriverActivating {
    var state: GunDriverState = .notRequested {
        didSet { onStateChange?(state) }
    }
    var onStateChange: ((GunDriverState) -> Void)?
    /// The state `start()` moves to, as macOS would answer.
    var stateAfterStart: GunDriverState = .activated
    private(set) var startCount = 0

    func start() {
        startCount += 1
        state = stateAfterStart
    }
}

final class FakeWatchdog: GunWatchdogService {
    var registerResult: GunWatchdogStatus = .registered
    var current: GunWatchdogStatus?
    private(set) var registerCount = 0

    func registerIfNeeded() -> GunWatchdogStatus {
        registerCount += 1
        current = registerResult == .registered ? .alreadyEnabled : registerResult
        return registerResult
    }

    func unregister() -> GunWatchdogStatus { .unregistered }

    func currentStatus() -> GunWatchdogStatus? { current }
}

@MainActor
final class FakeSettingsOpener: SystemSettingsOpening {
    private(set) var opened: [SystemSettingsPane] = []
    func open(_ pane: SystemSettingsPane) { opened.append(pane) }
}

/// A light gun setup controller over fakes, with the fakes to drive it.
@MainActor
struct LightGunSetupHarness {
    let detector = FakeGunDetector()
    let inputMonitoring = FakeInputMonitoring()
    let driver = FakeGunDriver()
    let watchdog = FakeWatchdog()
    let settings = FakeSettingsOpener()
    let controller: LightGunSetupController

    init() {
        controller = LightGunSetupController(
            detector: detector,
            inputMonitoring: inputMonitoring,
            driver: driver,
            watchdog: watchdog,
            settings: settings
        )
    }
}
