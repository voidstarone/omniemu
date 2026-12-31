import AppKit
import GunCalibrationLib
import HIDAccess
import OnGunCalibrationLib

/// Gun calibration helper. Two ways to run it:
///
/// - No arguments, or `--helper [--screen N]`: helper mode. OmniEmu launches
///   it from inside the app bundle with `--helper --screen N` (so the first
///   request cannot be lost before the helper listens) and drives later
///   requests over the distributed notification center; it exits when
///   OmniEmu goes away.
/// - With a subcommand: standalone command-line tool (see `CalibratorCLI`).
@main
@MainActor
enum GunCalibratorMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let guns = RetroShooterConnections.live()
        if arguments.isEmpty || arguments.first == "--helper" {
            runHelper(
                initialScreen: screen(in: arguments),
                registry: OnGunCalibrationRegistry(backends: [RetroShooterCalibrationBackend(makeLink: guns.makeLink)])
            )
        } else {
            do {
                try CalibratorCLI(guns: guns).run(arguments)
            } catch {
                FileHandle.standardError.write(Data("gun-calibrator: \(error)\n".utf8))
                exit(2)
            }
        }
    }

    private static func screen(in arguments: [String]) -> Int? {
        guard let index = arguments.firstIndex(of: "--screen"), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1])
    }

    static func makeTriggerMonitor() -> GunTriggerMonitor {
        GunTriggerMonitor(access: HIDDeviceAccessImpl(
            matching: [.genericDesktop], on: CFRunLoopGetMain(), opensAll: true, delivery: .afterwards
        ))
    }

    private static func runHelper(initialScreen: Int?, registry: OnGunCalibrationRegistry) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let signals = DistributedNotificationCenter.default()
        let overlay = CalibrationOverlayController(registry: registry, monitor: makeTriggerMonitor(), app: app)
        let service = CalibrationService(
            display: overlay,
            observer: GunCalibrationNotificationObserver(center: signals),
            currentParentPID: { getppid() },
            exitProcess: { Darwin.exit($0) }
        )
        service.start()

        let closed = GunCalibrationClosedNotifier(center: signals)
        overlay.onDismiss = { [weak overlay] in
            // OmniEmu stops forwarding Esc, and after a save follows up with
            // aim fine-tuning (MAME + emulators).
            closed.post(saved: overlay?.savedAny == true)
        }
        app.mainMenu = makeMenu()
        if let initialScreen {
            overlay.present(screenIndex: initialScreen)
        }

        app.run()
    }

    static func makeMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: String(localized: "Quit Gun Calibrator"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        return mainMenu
    }
}
