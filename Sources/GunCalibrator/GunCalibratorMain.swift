import AppKit
import GunCalibrationLib
import OnGunCalibrationLib

/// Gun calibration helper. Two ways to run it:
///
/// - No arguments, or `--helper [--screen N]`: helper mode. Mamer launches
///   it from inside the app bundle with `--helper --screen N` (so the first
///   request cannot be lost before the helper listens) and drives later
///   requests over the distributed notification center; it exits when
///   Mamer goes away.
/// - With a subcommand: standalone command-line tool (see `CalibratorCLI`).
@main
@MainActor
enum GunCalibratorMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.isEmpty || arguments.first == "--helper" {
            runHelper(initialScreen: screen(in: arguments))
        } else {
            do {
                try CalibratorCLI.run(arguments)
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

    private static func runHelper(initialScreen: Int?) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let overlay = CalibrationOverlayController()
        let service = CalibrationService(
            display: overlay,
            observer: GunCalibrationNotificationObserver(),
            currentParentPID: { getppid() },
            exitProcess: { Darwin.exit($0) }
        )
        service.start()

        overlay.onDismiss = { [weak overlay] in
            // Mamer stops forwarding Esc, and after a save follows up with
            // aim fine-tuning (MAME + emulators).
            GunCalibrationClosedNotifier.post(saved: overlay?.savedAny == true)
        }
        buildMenu()
        if let initialScreen {
            overlay.present(screenIndex: initialScreen)
        }

        app.run()
    }

    static func buildMenu() {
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
