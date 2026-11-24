import AppKit
import GunCalibrationLib

/// Gun calibration helper: a separate process that draws the Retro Shooter
/// crosshair-setting screen (fullscreen bullseyes) above everything else.
/// Mamer controls it over the distributed notification center and it exits
/// on its own when Mamer goes away. Runs as a regular app so it appears in
/// Cmd-Tab and can be quit with Cmd+Q.
@main
@MainActor
enum GunCalibratorMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let service = CalibrationService(
            display: CalibrationOverlayController(),
            observer: GunCalibrationNotificationObserver(),
            currentParentPID: { getppid() },
            exitProcess: { Darwin.exit($0) }
        )
        service.start()

        buildMenu()

        app.run()
    }

    private static func buildMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Gun Calibrator",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }
}
