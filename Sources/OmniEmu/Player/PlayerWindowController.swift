import AppKit
import PlayerControl

/// How a game is shown.
enum PlayerWindowStyle: Equatable, Sendable {
    /// In a window like any other, which can go full screen.
    case window
    /// All over the screen, below the menu bar's place at its top edge.
    case screen
    /// All over the screen, for guns that aim by it and must not pull the
    /// menu bar down.
    case screenForGuns

    init(for game: PlayerDescription, isInCabinet: Bool) {
        self = game.usesGuns ? .screenForGuns : game.isLinked || isInCabinet ? .screen : .window
    }
}

/// Hides the Dock and the menu bar around a game that covers the screen.
@MainActor
protocol ScreenCovering {
    func cover(withMenuBar: Bool)
    func uncover()
}

@MainActor
struct ScreenCoveringImpl: ScreenCovering {
    let app: NSApplication

    func cover(withMenuBar: Bool) {
        // Cabinet mode's own Space has neither.
        guard !app.currentSystemPresentationOptions.contains(.fullScreen) else { return }
        app.presentationOptions = withMenuBar ? [.autoHideDock, .autoHideMenuBar] : [.hideDock, .hideMenuBar]
    }

    func uncover() {
        guard !app.currentSystemPresentationOptions.contains(.fullScreen) else { return }
        app.presentationOptions = []
    }
}

/// The window of a game in the built-in player, with its control bar and its
/// menus, which stand in the menu bar while the window is in front.
@MainActor
final class PlayerWindowController: NSObject, PlayerWindowShowing, NSWindowDelegate {
    struct Services {
        let app: AppActivating
        let menuHost: MenuBarHosting
        let notifications: NotificationCenter
        let defaults: UserDefaults
        let covering: ScreenCovering
        let hosting: LayerHosting
        let makePointerLock: @MainActor () -> PointerLocking
        let makeKeyboardReader: @MainActor () -> KeyboardReading
        let makeMouseReader: @MainActor () -> MouseReading
        let settings: SystemSettingsOpening
        let keyNames: KeyNaming
        let screen: @MainActor () -> NSScreen?
    }

    private static let frameName = "PlayerWindow"
    private static let fullScreenKey = "playerWindowIsFullScreen"

    var onFrontChange: (() -> Void)?
    var onQuit: (() -> Void)? {
        get { player.onQuit }
        set { player.onQuit = newValue }
    }

    private let style: PlayerWindowStyle
    private let services: Services
    private let player: RemotePlayer
    private let game: HostedGameView
    private let view: PlayerView
    private let window: NSWindow
    private var menuBar: PlayerMenuBar?
    /// OmniEmu's, while the game's is shown.
    private var ownMenu: NSMenu?
    private var isClosing = false

    init(
        _ description: PlayerDescription, style: PlayerWindowStyle, services: Services,
        send: @escaping (HostMessage) -> Void
    ) {
        self.style = style
        self.services = services
        player = RemotePlayer(description, send: send)
        game = HostedGameView(
            showsPointer: description.usesGuns, keyboard: description.keyboard, keyboards: services.makeKeyboardReader(),
            mice: services.makeMouseReader(), hosting: services.hosting, notifications: services.notifications, send: send
        )
        let bar = ControlBar(player: player, keyNames: services.keyNames)
        view = PlayerView(
            game: game, bar: bar, followsMouse: !description.usesGuns, pointerLock: services.makePointerLock(),
            notifications: services.notifications
        )
        window = Self.makeWindow(style, on: services.screen())
        super.init()
        player.onChange = { [weak self, weak bar] in
            bar?.refresh()
            self?.menuBar?.updateOpenMenus()
        }
        player.onAllowInput = { [settings = services.settings] in settings.open(.inputMonitoring) }
        game.onInputBlocked = { [weak player] in player?.isInputBlocked = $0 }
        game.onQuit = { [weak player] in player?.quit() }
        window.title = description.title
        // Only a window with a title bar shows it; the controls menu always does.
        view.onPin = { [weak window] in window?.subtitle = $0 ? ControlsMenu.pointerHelp : "" }
        window.contentView = view
        window.delegate = self
        let toggleFullScreen: @MainActor () -> Void = { [weak window] in window?.toggleFullScreen(nil) }
        menuBar = PlayerMenuBar(
            player: player, keyNames: services.keyNames, notifications: services.notifications,
            toggleFullScreen: style == .window ? toggleFullScreen : nil,
            toggleControls: { [weak view] in view?.toggleControls() }
        )
    }

    var isInFront: Bool { window.isMainWindow }

    func receive(_ report: PlayerReport) {
        switch report {
        case .layer(let layer): game.show(layer)
        case .states(let states, let hasQuickState): player.keep(states, hasQuickState: hasQuickState)
        case .canUseStates(let canUseStates): player.learn(canUseStates: canUseStates)
        case .devices(let devices):
            player.devices = devices
            view.steersWithMouse = devices.steersWithMouse
            game.tellsKeyboardsApart = devices.tellsKeyboardsApart
            game.tellsMiceApart = devices.tellsMiceApart
        case .started, .failed: break
        }
    }

    func show() {
        services.app.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(game)
        if style == .window, services.defaults.bool(forKey: Self.fullScreenKey) { window.toggleFullScreen(nil) }
    }

    func close() {
        isClosing = true
        view.letPointerGo()
        game.stopReadingDevices()
        leaveFront()
        window.delegate = nil
        window.close()
    }

    private static func makeWindow(_ style: PlayerWindowStyle, on screen: NSScreen?) -> NSWindow {
        let window: NSWindow
        if style == .window {
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.contentMinSize = NSSize(width: 480, height: 360)
            window.collectionBehavior = .fullScreenPrimary
            window.center()
            window.setFrameAutosaveName(frameName)
        } else {
            // Covers the screen at once, without the animation into a Space
            // of its own, and joins cabinet mode in its Space.
            window = BorderlessWindow(
                contentRect: screen?.frame ?? .zero, styleMask: .borderless, backing: .buffered, defer: false
            )
            window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        }
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.backgroundColor = .black
        return window
    }

    // MARK: - Window delegate

    /// The window goes once the game has saved and ended.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        player.quit()
        return false
    }

    func windowDidBecomeMain(_ notification: Notification) {
        if let menuBar, services.menuHost.mainMenu !== menuBar.menu {
            ownMenu = services.menuHost.mainMenu
            services.menuHost.mainMenu = menuBar.menu
        }
        if style != .window { services.covering.cover(withMenuBar: style == .screen) }
        // Above the menu bar's place, also in cabinet mode's Space.
        if style == .screenForGuns { window.level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 1) }
        onFrontChange?()
    }

    func windowDidResignMain(_ notification: Notification) { leaveFront() }

    func windowDidEnterFullScreen(_ notification: Notification) { services.defaults.set(true, forKey: Self.fullScreenKey) }

    func windowWillExitFullScreen(_ notification: Notification) {
        if !isClosing { services.defaults.set(false, forKey: Self.fullScreenKey) }
    }

    /// Other windows and apps get their menu bar back, and may come above.
    private func leaveFront() {
        if let ownMenu {
            services.menuHost.mainMenu = ownMenu
            self.ownMenu = nil
        }
        if style != .window { services.covering.uncover() }
        window.level = .normal
        onFrontChange?()
    }
}

/// Borderless windows refuse keyboard focus by default.
private final class BorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
