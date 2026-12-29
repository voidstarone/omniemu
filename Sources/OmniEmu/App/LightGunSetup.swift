import Foundation

/// The Input Monitoring privacy setting (kTCCServiceListenEvent) that gates
/// reading HID devices, guns included.
enum InputMonitoringAccess: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
}

@MainActor
protocol InputMonitoringPermission {
    var access: InputMonitoringAccess { get }
    /// Shows the system prompt when the user has not answered yet; does
    /// nothing once they have (only System Settings can change it then).
    func request()
}

/// Whether a physical light gun is plugged in. Must not need any privacy
/// permission, since it runs before the user has granted one.
@MainActor
protocol ConnectedGunDetecting {
    func isGunConnected() -> Bool
}

/// The System Settings panes light gun setup sends the user to.
enum SystemSettingsPane: Equatable, Sendable {
    case inputMonitoring
    /// Login Items & Extensions: background items and driver extensions.
    case loginItemsAndExtensions
}

@MainActor
protocol SystemSettingsOpening {
    func open(_ pane: SystemSettingsPane)
}

/// One thing light guns need from macOS, as the setup page shows it.
struct LightGunSetupItem: Equatable {
    enum Kind: Equatable {
        case inputMonitoring
        case driver
        case watchdog
    }

    enum State: Equatable {
        case ready
        /// macOS is working on it; nothing for the user to do.
        case waiting
        /// The user has to act (see `action`).
        case needsAction
        /// Gave up; setup can still finish, the detail says why.
        case failed
    }

    enum Action: Equatable {
        case requestInputMonitoring
        case openSettings(SystemSettingsPane)
    }

    let kind: Kind
    let title: String
    let detail: String
    let state: State
    let action: Action?
    let actionTitle: String?

    init(kind: Kind, title: String, detail: String, state: State, action: Action? = nil, actionTitle: String? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.state = state
        self.action = action
        self.actionTitle = actionTitle
    }
}

/// Snapshot of light gun setup. Pure, so what the page shows and when it
/// lets the user leave is testable without macOS.
struct LightGunSetupStatus: Equatable {
    var gunConnected: Bool
    /// The user's own choice; a connected gun turns light guns on anyway.
    var userEnabled: Bool
    var driver: GunDriverState
    /// Nil until the daemon has been registered.
    var watchdog: GunWatchdogStatus?
    var inputMonitoring: InputMonitoringAccess

    /// A connected gun makes setup mandatory.
    var enabled: Bool { gunConnected || userEnabled }

    /// With a gun plugged in, setup must have nothing left waiting on the
    /// user or macOS. A failed step does not hold the user back: they
    /// could never leave otherwise.
    var canFinish: Bool {
        guard enabled else { return true }
        return items.allSatisfy { $0.state == .ready || $0.state == .failed } || !gunConnected
    }

    /// What the page lists; empty while light guns are off.
    var items: [LightGunSetupItem] {
        guard enabled else { return [] }
        return [inputMonitoringItem, driverItem, watchdogItem]
    }

    private var inputMonitoringItem: LightGunSetupItem {
        let title = String(localized: "Input Monitoring")
        switch inputMonitoring {
        case .granted:
            return LightGunSetupItem(kind: .inputMonitoring, title: title, detail: String(localized: "Allowed. OmniEmu can read the guns."), state: .ready)
        case .notDetermined:
            return LightGunSetupItem(
                kind: .inputMonitoring, title: title,
                detail: String(localized: "OmniEmu needs this to read the guns."),
                state: .needsAction, action: .requestInputMonitoring, actionTitle: String(localized: "Allow…")
            )
        case .denied:
            return LightGunSetupItem(
                kind: .inputMonitoring, title: title,
                detail: String(localized: "Turned off. Turn OmniEmu on in Privacy & Security → Input Monitoring."),
                state: .needsAction, action: .openSettings(.inputMonitoring), actionTitle: String(localized: "Open System Settings")
            )
        }
    }

    private var driverItem: LightGunSetupItem {
        let title = String(localized: "Light gun driver")
        switch driver {
        case .notRequested, .activating:
            return LightGunSetupItem(kind: .driver, title: title, detail: String(localized: "Installing…"), state: .waiting)
        case .needsApproval:
            return LightGunSetupItem(
                kind: .driver, title: title,
                detail: String(localized: "Allow OmniEmu in General → Login Items & Extensions → Driver Extensions."),
                state: .needsAction, action: .openSettings(.loginItemsAndExtensions), actionTitle: String(localized: "Open System Settings")
            )
        case .activated:
            return LightGunSetupItem(kind: .driver, title: title, detail: String(localized: "Installed. Guns no longer move the pointer."), state: .ready)
        case .needsRestart:
            return LightGunSetupItem(kind: .driver, title: title, detail: String(localized: "Allowed. Restart the Mac to finish installing it."), state: .ready)
        case .failed(let reason):
            return LightGunSetupItem(kind: .driver, title: title, detail: String(localized: "Could not install: \(reason)"), state: .failed)
        }
    }

    private var watchdogItem: LightGunSetupItem {
        let title = String(localized: "Gun watchdog")
        switch watchdog {
        case nil, .unregistered:
            return LightGunSetupItem(kind: .watchdog, title: title, detail: String(localized: "Registering…"), state: .waiting)
        case .registered, .alreadyEnabled:
            return LightGunSetupItem(kind: .watchdog, title: title, detail: String(localized: "Running in the background."), state: .ready)
        case .requiresApproval:
            return LightGunSetupItem(
                kind: .watchdog, title: title,
                detail: String(localized: "Allow OmniEmu under Allow in the Background in General → Login Items & Extensions."),
                state: .needsAction, action: .openSettings(.loginItemsAndExtensions), actionTitle: String(localized: "Open System Settings")
            )
        case .failed(let reason):
            return LightGunSetupItem(kind: .watchdog, title: title, detail: String(localized: "Could not register: \(reason)"), state: .failed)
        }
    }
}

/// Runs light gun setup: installs the driver and watchdog once light guns
/// are on, asks for Input Monitoring, and keeps `status` current while the
/// user approves things in System Settings or plugs a gun in.
@MainActor
final class LightGunSetupController {
    private let detector: ConnectedGunDetecting
    private let inputMonitoring: InputMonitoringPermission
    private let driver: GunDriverActivating
    private let watchdog: GunWatchdogService
    private let settings: SystemSettingsOpening
    private var installStarted = false
    private var pollTimer: Timer?

    private(set) var status: LightGunSetupStatus {
        didSet {
            guard status != oldValue else { return }
            onChange?(status)
        }
    }
    /// Told whenever `status` changes.
    var onChange: ((LightGunSetupStatus) -> Void)?

    init(
        detector: ConnectedGunDetecting,
        inputMonitoring: InputMonitoringPermission,
        driver: GunDriverActivating,
        watchdog: GunWatchdogService,
        settings: SystemSettingsOpening
    ) {
        self.detector = detector
        self.inputMonitoring = inputMonitoring
        self.driver = driver
        self.watchdog = watchdog
        self.settings = settings
        status = LightGunSetupStatus(
            gunConnected: false,
            userEnabled: false,
            driver: driver.state,
            watchdog: nil,
            inputMonitoring: inputMonitoring.access
        )
        driver.onStateChange = { [weak self] state in
            self?.status.driver = state
        }
    }

    /// Re-reads what can change behind the app's back (a gun plugged in,
    /// a setting allowed in System Settings) and starts the install once
    /// light guns are on.
    func refresh() {
        var next = status
        next.gunConnected = detector.isGunConnected()
        next.inputMonitoring = inputMonitoring.access
        next.driver = driver.state
        if installStarted, let current = watchdog.currentStatus() {
            next.watchdog = current
        }
        status = next
        installIfEnabled()
    }

    func setUserEnabled(_ enabled: Bool) {
        status.userEnabled = enabled
        installIfEnabled()
    }

    func perform(_ action: LightGunSetupItem.Action) {
        switch action {
        case .requestInputMonitoring:
            inputMonitoring.request()
        case .openSettings(let pane):
            settings.open(pane)
        }
        refresh()
    }

    /// Polls while the page is on screen: approvals and plugged-in guns
    /// arrive without any notification OmniEmu can observe.
    func startMonitoring(interval: TimeInterval = 1) {
        refresh()
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func installIfEnabled() {
        guard status.enabled, !installStarted else { return }
        installStarted = true
        if status.inputMonitoring == .notDetermined {
            inputMonitoring.request()
        }
        driver.start()
        status.watchdog = watchdog.registerIfNeeded()
        status.inputMonitoring = inputMonitoring.access
    }
}
