import Foundation
import os.log
import ServiceManagement

/// Outcome of a gun watchdog daemon registration request.
enum GunWatchdogStatus: Equatable, Sendable {
    /// Registered by this request.
    case registered
    /// Registration threw, but the daemon was already enabled (the usual
    /// case on every launch after the first).
    case alreadyEnabled
    /// Registered but waiting for the user's approval in System Settings.
    case requiresApproval
    /// Removed by an unregister request.
    case unregistered
    /// The request failed; the description is the system error.
    case failed(String)
}

/// The gun watchdog launchd daemon (embedded at Contents/Library/
/// LaunchDaemons/com.tlee.Mamer.gunwatchdog.plist). It watches gun
/// attach/detach through IOKit notifications and kills the scratch gunwarp
/// cursor tool the moment the explicit cursor-control opt-in is off or the
/// last gun is unplugged, so a stale gunwarp cannot pin the system cursor
/// at the edge of the screen. It keeps running after the app quits.
protocol GunWatchdogService {
    /// Idempotent: registering an enabled daemon reports `.alreadyEnabled`.
    @discardableResult
    func registerIfNeeded() -> GunWatchdogStatus
    @discardableResult
    func unregister() -> GunWatchdogStatus
    /// The daemon's state as launchd reports it now, without registering:
    /// what a setup screen polls while the user approves it in System
    /// Settings. Nil when the daemon has not been registered.
    func currentStatus() -> GunWatchdogStatus?
}

/// The launchd registration surface of `SMAppService`, so the status
/// mapping is testable without touching launchd.
protocol LaunchDaemonRegistration {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

/// `SMAppService.daemon` behind `LaunchDaemonRegistration`. The service
/// handle is created on first use, so building the app's collaborators
/// never touches ServiceManagement when the gun pipeline is off.
final class LaunchDaemonRegistrationImpl: LaunchDaemonRegistration {
    private let plistName: String
    private lazy var service = SMAppService.daemon(plistName: plistName)

    init(plistName: String) {
        self.plistName = plistName
    }

    var status: SMAppService.Status { service.status }

    func register() throws {
        try service.register()
    }

    func unregister() throws {
        try service.unregister()
    }
}

final class GunWatchdogServiceImpl: GunWatchdogService {
    static let plistName = "com.tlee.Mamer.gunwatchdog.plist"

    private let daemon: LaunchDaemonRegistration
    private let log: (OSLogType, String) -> Void

    init(
        daemon: LaunchDaemonRegistration = LaunchDaemonRegistrationImpl(plistName: GunWatchdogServiceImpl.plistName),
        log: @escaping (OSLogType, String) -> Void = { type, message in os_log(type, "%{public}@", message) }
    ) {
        self.daemon = daemon
        self.log = log
    }

    @discardableResult
    func registerIfNeeded() -> GunWatchdogStatus {
        do {
            try daemon.register()
            log(.info, "GunWatchdogService: daemon registered")
            return .registered
        } catch {
            return registrationFailed(error)
        }
    }

    func currentStatus() -> GunWatchdogStatus? {
        switch daemon.status {
        case .enabled: return .alreadyEnabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered, .notFound: return nil
        @unknown default: return nil
        }
    }

    @discardableResult
    func unregister() -> GunWatchdogStatus {
        do {
            try daemon.unregister()
            log(.info, "GunWatchdogService: daemon unregistered")
            return .unregistered
        } catch {
            log(.error, "GunWatchdogService: unregister failed: \(String(describing: error))")
            return .failed(String(describing: error))
        }
    }

    /// `register()` throws for an already-enabled daemon too; only a daemon
    /// that is not enabled afterwards is a real failure.
    private func registrationFailed(_ error: Error) -> GunWatchdogStatus {
        switch daemon.status {
        case .enabled:
            return .alreadyEnabled
        case .requiresApproval:
            log(.error, "GunWatchdogService: register failed: \(String(describing: error))")
            return .requiresApproval
        default:
            log(.error, "GunWatchdogService: register failed: \(String(describing: error))")
            return .failed(String(describing: error))
        }
    }
}
