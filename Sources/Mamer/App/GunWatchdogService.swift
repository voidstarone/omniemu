import os.log
import ServiceManagement

/// Registers the gun watchdog launchd daemon via SMAppService.
///
/// The daemon (embedded at Contents/Library/LaunchDaemons/
/// com.tlee.Mamer.gunwatchdog.plist) watches gun attach/detach through
/// IOKit notifications and kills the scratch gunwarp cursor tool the
/// moment the explicit cursor-control opt-in is off or the last gun is
/// unplugged, so a stale gunwarp cannot pin the system cursor at the edge
/// of the screen. It keeps running after the app quits; registration is
/// idempotent.
enum GunWatchdogService {
    static func registerIfNeeded() {
        let service = SMAppService.daemon(plistName: "com.tlee.Mamer.gunwatchdog.plist")
        do {
            try service.register()
            os_log(.info, "GunWatchdogService: daemon registered")
        } catch {
            if service.status != .enabled {
                os_log(.error, "GunWatchdogService: register failed: %{public}@", String(describing: error))
            }
        }
    }
}
