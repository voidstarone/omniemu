import AppKit
import SindenHelperLib

/// Sinden border helper: a background process that draws the white tracking
/// border above everything else. OmniEmu controls it over the distributed
/// notification center and it exits on its own when OmniEmu goes away.
/// Runs as a regular app so it appears in Cmd-Tab and can be quit with
/// Cmd+Q when the border needs to be removed entirely.
@main
@MainActor
enum SindenHelperMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let signals = DistributedNotificationCenter.default()
        let service = SindenHelperService(
            display: SindenOverlayController(),
            observer: SindenNotificationObserver(center: signals),
            poster: SindenNotificationPoster(center: signals),
            currentParentPID: { getppid() },
            exitProcess: { Darwin.exit($0) },
            makeWindowFitter: { pid, thickness in
                SindenWindowFitter(
                    pid: pid,
                    thicknessFraction: thickness,
                    windowInfo: SindenWindowTools.windowInfo,
                    setWindowFrame: SindenWindowTools.setWindowFrame
                )
            }
        )
        service.start()

        // Cmd+Shift+B dismisses/restores the border at any time, from any
        // app, no permissions needed.
        let hotKey = SindenHotKey { service.toggleDismissed() }
        hotKey.register()

        app.mainMenu = makeMenu()

        // `run` never returns here on its own; the hotkey must outlive it.
        withExtendedLifetime(hotKey) { app.run() }
    }

    private static func makeMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Sinden Helper",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        return mainMenu
    }
}
