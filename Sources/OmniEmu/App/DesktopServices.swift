import Clocks
import AppKit
import Clocks
import GunCalibrationLib
import SindenHelperLib

/// What OmniEmu uses of the desktop it runs on: the app itself, the user's
/// accessibility choices, the browser and the notification centers.
@MainActor
struct DesktopServices {
    let app: AppActivating
    let quitter: AppQuitting
    /// Shows the menu bar.
    let menuHost: MenuBarHosting
    let aboutPanel: AboutPanelPresenting
    let appearance: AppearanceSwitching
    /// Nil for a build that does not update itself.
    let updates: (UpdateChecking & UpdatePreferences)?
    let accessibility: AccessibilityReading
    let links: LinkOpening
    let frontmostApp: FrontmostAppObserver
    let fileRevealer: @MainActor (FileSystem) -> FileRevealing
    let visibleWindows: @MainActor () -> [NSWindow]
    let menuBarHeight: () -> CGFloat
    /// Clears the screen around a game that covers it.
    let screenCovering: ScreenCovering
    /// OmniEmu's own small choices, such as the tab shown last.
    let defaults: UserDefaults
    /// Notifications within OmniEmu.
    let notifications: NotificationCenter
    /// Notifications to and from OmniEmu's helpers and player.
    let helperSignals: DistributedNotificationCenter
    /// Seconds since the Mac started, the clock input events carry.
    let clock: UptimeClock

    static func live() -> DesktopServices {
        let app = NSApplication.shared, workspace = NSWorkspace.shared
        let links = LinkOpenerImpl(workspace: workspace)
        return DesktopServices(
            app: AppActivatorImpl(app: app),
            quitter: AppQuitterImpl(app: app),
            menuHost: app,
            aboutPanel: AboutPanelPresenterImpl(
                identity: AppIdentity(infoDictionary: Bundle.main.infoDictionary ?? [:], icon: app.applicationIconImage), links: links
            ),
            appearance: AppearanceSwitcherImpl(target: app),
            updates: SparkleUpdaterImpl(infoDictionary: Bundle.main.infoDictionary ?? [:], courtesy: UpdateCourtesy()),
            accessibility: AccessibilityReaderImpl(workspace: workspace),
            links: links,
            frontmostApp: WorkspaceFrontmostAppObserverImpl(workspace: workspace),
            fileRevealer: { WorkspaceFileRevealerImpl(fs: $0, workspace: workspace) },
            visibleWindows: { app.windows.filter(\.isVisible) },
            menuBarHeight: { app.mainMenu?.menuBarHeight ?? 0 },
            screenCovering: ScreenCoveringImpl(app: app),
            defaults: .standard,
            notifications: .default,
            helperSignals: .default(),
            clock: UptimeClockImpl()
        )
    }

    /// The windows the built-in player's games are shown in.
    func makePlayerWindows(files: FileSystem, clock: DateClock) -> PlayerWindowHosting {
        let permission = InputMonitoringPermissionImpl()
        let services = PlayerWindowController.Services(
            app: app, menuHost: menuHost, notifications: notifications, defaults: defaults,
            duplicate: DuplicateMemoryImpl(defaults: defaults), covering: screenCovering,
            hosting: LayerHostingImpl(), makePointerLock: { PointerLockImpl() },
            makeKeyboardReader: { KeyboardReaderImpl(access: .live(KeyboardReaderImpl.matches), permission: permission) },
            makeMouseReader: { MouseReaderImpl(access: .live(MouseReaderImpl.matches), permission: permission) }, settings: SystemSettingsOpenerImpl(links: links),
            keyNames: KeyNamingImpl(), stateLoadPrompt: StateLoadPromptImpl(pictures: StatePictureLoaderImpl(files: files)),
            screen: { NSScreen.main ?? NSScreen.screens.first }
        )
        return PlayerWindowsImpl(
            makeWindow: { PlayerWindowController($0, style: $1, services: services, send: $2) },
            forceQuit: { kill($0, SIGKILL) },
            clock: clock
        )
    }
}

/// Brings OmniEmu in front of the other apps, or lets one of them pass.
@MainActor
protocol AppActivating: AnyObject {
    var isActive: Bool { get }
    func activate()
    func yieldActivation(to application: NSRunningApplication)
}

@MainActor
final class AppActivatorImpl: AppActivating {
    private let app: NSApplication

    init(app: NSApplication) {
        self.app = app
    }

    var isActive: Bool { app.isActive }
    func activate() { app.activate(ignoringOtherApps: true) }
    func yieldActivation(to application: NSRunningApplication) { app.yieldActivation(to: application) }
}

/// Shows menus in the menu bar.
@MainActor
protocol MenuBarHosting: AnyObject {
    var mainMenu: NSMenu? { get set }
    /// The one that lists the open windows.
    var windowsMenu: NSMenu? { get set }
}

extension NSApplication: MenuBarHosting {}

/// Ends OmniEmu.
@MainActor
protocol AppQuitting: AnyObject {
    func quit()
}

@MainActor
final class AppQuitterImpl: AppQuitting {
    private let app: NSApplication

    init(app: NSApplication) {
        self.app = app
    }

    func quit() { app.terminate(nil) }
}

/// The user's accessibility choices in System Settings.
@MainActor
protocol AccessibilityReading: AnyObject {
    var reducesMotion: Bool { get }
    var isVoiceOverRunning: Bool { get }
}

@MainActor
final class AccessibilityReaderImpl: AccessibilityReading {
    private let workspace: NSWorkspace

    init(workspace: NSWorkspace) {
        self.workspace = workspace
    }

    var reducesMotion: Bool { workspace.accessibilityDisplayShouldReduceMotion }
    var isVoiceOverRunning: Bool { workspace.isVoiceOverEnabled }
}

/// Opens a link in the app that handles it.
@MainActor
protocol LinkOpening: AnyObject {
    func open(_ link: URL)
}

@MainActor
final class LinkOpenerImpl: LinkOpening {
    private let workspace: NSWorkspace

    init(workspace: NSWorkspace) {
        self.workspace = workspace
    }

    func open(_ link: URL) { workspace.open(link) }
}
