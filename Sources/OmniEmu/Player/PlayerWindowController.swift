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
        let stateLoadPrompt: StateLoadPrompting
        let screen: @MainActor () -> NSScreen?
    }

    private static let barMargin: CGFloat = 12
    private static let frameName = "PlayerWindow"
    private static let fullScreenKey = "playerWindowIsFullScreen"
    private static let statusBarKey = "playerWindowShowsStatusBar"
    private static let timerOverlayKey = "playerWindowShowsTimerInFullScreen"

    var onFrontChange: (() -> Void)?
    var onQuit: (() -> Void)? {
        get { player.onQuit }
        set { player.onQuit = newValue }
    }

    var onOverlayHostChange: (() -> Void)?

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
            showsPointer: description.usesGuns || description.screens != nil, keyboard: description.keyboard, keyboards: services.makeKeyboardReader(),
            mice: services.makeMouseReader(), hosting: services.hosting, notifications: services.notifications, send: send
        )
        let statusBar = StatusBar(player: player), timerOverlay = TimerOverlay()
        let statusBarSwitch = DisplaySwitchImpl(key: Self.statusBarKey, defaults: services.defaults)
        let overlaySwitch = DisplaySwitchImpl(key: Self.timerOverlayKey, defaults: services.defaults)
        let timerDisplays = TimerDisplays(statusBar: statusBarSwitch, overlay: overlaySwitch)
        let bar = ControlBar(player: player, keyNames: services.keyNames, timerDisplays: timerDisplays)
        view = PlayerView(
            game: game, bar: bar, statusBar: statusBar, timerOverlay: timerOverlay, keepsGameSize: description.usesGuns,
            followsMouse: !description.usesGuns, pointerLock: services.makePointerLock(), notifications: services.notifications
        )
        window = Self.makeWindow(style, on: services.screen())
        super.init()
        if style == .window { Self.fit(window, to: bar) }
        player.onChange = { [weak self, weak bar, weak statusBar, weak timerOverlay] in
            bar?.refresh()
            statusBar?.showDisc()
            if let player = self?.player {
                for view: RunStatusShowing? in [statusBar, timerOverlay] {
                    view?.show(waitingFor: player.currentRunHold)
                }
            }
            self?.menuBar?.updateOpenMenus()
        }
        player.onTimerChange = { [weak statusBar, weak timerOverlay] in
            statusBar?.show($0)
            timerOverlay?.show($0)
        }
        view.onFullScreenChange = { [weak statusBarSwitch] in statusBarSwitch?.isUsable = !$0 }
        view.isFullScreen = style != .window
        view.showsTimerInFullScreen = overlaySwitch.isOn
        overlaySwitch.onChange = { [weak view] in view?.showsTimerInFullScreen = $0 }
        view.showsStatusBar = statusBarSwitch.isOn
        statusBarSwitch.onChange = { [weak view] in view?.showsStatusBar = $0 }
        player.onAllowInput = { [settings = services.settings] in settings.open(.inputMonitoring) }
        player.onAskToLoad = { [weak window, prompt = services.stateLoadPrompt] save, answer in
            guard let window, window.attachedSheet == nil else { return answer(false) }
            prompt.ask(toLoad: save, in: window, answer: answer)
        }
        game.onInputBlocked = { [weak player] in player?.isInputBlocked = $0 }
        game.onQuit = { [weak player] in player?.quit() }
        (window as? PlayerWindow)?.onOverlay = { [weak game] in game?.isFrozen = $0 }
        window.title = description.title
        // Only a window with a title bar shows it; the controls menu always does.
        view.onPin = { [weak window] in window?.subtitle = $0 ? ControlsMenu.pointerHelp : "" }
        window.contentView = view
        window.delegate = self
        let toggleFullScreen: @MainActor () -> Void = { [weak window] in window?.toggleFullScreen(nil) }
        menuBar = PlayerMenuBar(
            player: player, keyNames: services.keyNames, timerDisplays: timerDisplays, notifications: services.notifications,
            toggleFullScreen: style == .window ? toggleFullScreen : nil,
            toggleControls: { [weak view] in view?.toggleControls() }
        )
    }

    var states: SavedStateControlling { player }
    var controls: PlayerControlling { player }

    var isInFront: Bool { window.isMainWindow }

    /// Until the window is out of full screen, the overlay keeps all of that.
    var overlayHost: (any GameOverlayHostWindow)? {
        style == .window && !window.styleMask.contains(.fullScreen) ? window as? PlayerWindow : nil
    }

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
        case .timer(let timer): player.learn(timer)
        case .runHold(let hold): player.learn(hold)
        case .disc(let disc): player.learn(disc: disc)
        case .started, .coins, .failed: break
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
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        view.letPointerGo()
        game.stopReadingDevices()
        leaveFront()
        window.delegate = nil
        window.close()
    }

    private static func makeWindow(_ style: PlayerWindowStyle, on screen: NSScreen?) -> NSWindow {
        let window: NSWindow
        if style == .window {
            window = PlayerWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.contentMinSize = NSSize(width: 600, height: 450)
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

    /// Games differ in how many controls they have, and the window opens as
    /// wide as the last game's.
    static func fit(_ window: NSWindow, to bar: NSView) {
        let width = max(window.contentMinSize.width, bar.fittingSize.width + 2 * barMargin)
        window.contentMinSize.width = width
        let size = window.contentRect(forFrameRect: window.frame).size
        if size.width < width { window.setContentSize(NSSize(width: width, height: size.height)) }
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
        onOverlayHostChange?()
    }

    func windowDidResignMain(_ notification: Notification) { leaveFront() }

    func windowDidMove(_ notification: Notification) { onOverlayHostChange?() }
    func windowDidResize(_ notification: Notification) { onOverlayHostChange?() }
    func windowDidMiniaturize(_ notification: Notification) { onOverlayHostChange?() }
    func windowDidDeminiaturize(_ notification: Notification) { onOverlayHostChange?() }

    func windowDidEnterFullScreen(_ notification: Notification) {
        view.isFullScreen = true
        services.defaults.set(true, forKey: Self.fullScreenKey)
        onOverlayHostChange?()
    }

    func windowDidExitFullScreen(_ notification: Notification) { onOverlayHostChange?() }

    func windowWillExitFullScreen(_ notification: Notification) {
        view.isFullScreen = false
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

/// The window of a game that does not cover the screen.
final class PlayerWindow: NSWindow, GameOverlayHostWindow {
    var onOverlay: ((_ isUnder: Bool) -> Void)?
    var isUnderOverlay = false {
        didSet { if isUnderOverlay != oldValue { onOverlay?(isUnderOverlay) } }
    }

    override var canBecomeKey: Bool { !isUnderOverlay && super.canBecomeKey }
}

/// Borderless windows refuse keyboard focus by default.
private final class BorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
