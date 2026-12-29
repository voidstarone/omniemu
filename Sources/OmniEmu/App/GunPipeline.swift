import Foundation
import GunWatchdogLib

/// The virtual-HID pipeline: the OmniEmuGunHID extension claims the real guns
/// and publishes virtual devices in their place, and the watchdog daemon
/// guards the cursor tool.
@MainActor
final class GunPipeline {
    private let watchdog: GunWatchdogService
    private let makeDriver: @MainActor () -> GunDriverActivating
    /// Retained so the system extension request keeps its delegate.
    private var driver: GunDriverActivating?

    init(watchdog: GunWatchdogService, makeDriver: @escaping @MainActor () -> GunDriverActivating) {
        self.watchdog = watchdog
        self.makeDriver = makeDriver
    }

    /// Starts the pipeline the first time it is wanted. Turning it off only
    /// stops OmniEmu from using it: the extension belongs to macOS.
    func setEnabled(_ enabled: Bool) {
        guard enabled, driver == nil else { return }
        let driver = makeDriver()
        driver.start()
        self.driver = driver
        // The watchdog daemon kills the scratch gunwarp cursor tool the
        // moment the opt-in is off or the last gun is unplugged.
        watchdog.registerIfNeeded()
    }
}
