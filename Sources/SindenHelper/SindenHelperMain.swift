import AppKit
import SindenHelperLib

/// Sinden border helper: a background process that draws the white tracking
/// border above everything else. Mamer controls it over the distributed
/// notification center and it exits on its own when Mamer goes away.
/// Runs as a regular app so it appears in Cmd-Tab and can be quit with
/// Cmd+Q when the border needs to be removed entirely.
@main
@MainActor
enum SindenHelperMain {
    /// Keeps the hotkey handler alive for the whole session.
    private static var hotKey: SindenHotKey?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let service = SindenHelperService(
            display: SindenOverlayController(),
            observer: SindenNotificationObserver(),
            currentParentPID: { getppid() },
            exitProcess: { Darwin.exit($0) }
        )
        service.start()

        // Cmd+Shift+B dismisses/restores the border at any time, from any
        // app, no permissions needed.
        hotKey = SindenHotKey { service.toggleDismissed() }
        hotKey?.register()

        buildMenu()

        app.run()
    }

    private static func buildMenu() {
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
        NSApp.mainMenu = mainMenu
    }
}
