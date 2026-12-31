import Clocks
import AppKit

/// Takes the keyboard without activating OmniEmu: activating would switch
/// away from a game in its own full screen Space.
private final class GameOverlayPanel: NSPanel {
    var onCommand: ((GameOverlayCommand) -> Void)?
    var onBecomeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        onBecomeKey?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .upArrow?: onCommand?(.up)
        case .downArrow?: onCommand?(.down)
        case .carriageReturn?, .enter?: onCommand?(.activate)
        default:
            // Other keys are swallowed; passing them on only beeps.
            if event.charactersIgnoringModifiers == "\u{1B}" { onCommand?(.cancel) }
        }
    }
}

/// Shows the overlay in a borderless panel covering the game's display, or
/// only its window. There the panel is a child of the window: AppKit moves,
/// orders, minimises and restores the two together, and the panel still has
/// the keyboard to itself, as it does over a display.
@MainActor
final class GameOverlayPanelController: GameOverlayDisplaying {
    var onCommand: ((GameOverlayCommand) -> Void)?
    var onChoose: ((GameOverlayMenu.Item) -> Void)?

    private let artworkLoader: ArtworkImageLoader
    private let placing: GameOverlayPlacing
    private let pictures: StatePictureLoading
    private var pid: Int32?
    private var panel: NSPanel?
    private var view: GameOverlayView?
    private var timeUpdates: Timer?
    /// The window the panel is a child of.
    private var host: (any GameOverlayHostWindow)?
    /// The panel could not take the keyboard yet, or lost it with the window
    /// when that was minimised.
    private var awaitsKeyboard = false

    private let clock: DateClock

    init(artworkLoader: ArtworkImageLoader, placing: GameOverlayPlacing, pictures: StatePictureLoading, clock: DateClock) {
        self.clock = clock
        self.placing = placing
        self.pictures = pictures
        self.artworkLoader = artworkLoader
        placing.onOverlayPlaceChange = { [weak self] in self?.follow() }
    }

    var isInView: Bool { panel?.isVisible ?? true }

    func show(_ session: GameOverlaySession, menu: GameOverlayMenu) {
        hide()
        guard let place = placing.overlayPlace(forGame: session.pid) else { return }

        let view = GameOverlayView(session: session, items: menu.items, pictures: pictures)
        view.onChoose = { [weak self] in self?.onChoose?($0) }
        view.update(menu)
        view.updateTimes(now: clock.now)
        self.view = view

        let panel = GameOverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = view
        panel.onCommand = { [weak self] in self?.onCommand?($0) }
        // The user came back from another window of OmniEmu's: the game's menus
        // and Shift-Tab go with its window.
        panel.onBecomeKey = { [weak self] in self?.makeHostMain() }
        self.panel = panel
        pid = session.pid
        put(panel, at: place)

        timeUpdates = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                view?.updateTimes(now: self.clock.now)
            }
        }
        Task { [weak view, artworkLoader] in
            view?.artwork = await artworkLoader.image(for: session.game)
        }
    }

    func update(_ menu: GameOverlayMenu) {
        view?.update(menu)
    }

    func showNotice(_ text: String) {
        view?.showNotice(text)
    }

    func bringForward() {
        if let host { bringForward(host) }
    }

    func hide() {
        timeUpdates?.invalidate()
        timeUpdates = nil
        let hadKeyboard = panel?.isKeyWindow == true, host = host
        leaveHost()
        panel?.close()
        panel = nil
        view = nil
        pid = nil
        // Back to the game, unless the user went to another window.
        if hadKeyboard { host?.makeKey() }
    }

    // MARK: - Place

    private func follow() {
        guard let panel, let pid, let place = placing.overlayPlace(forGame: pid) else { return }
        put(panel, at: place)
    }

    private func put(_ panel: NSPanel, at place: GameOverlayPlace) {
        switch place {
        case .screen(let frame): cover(frame, with: panel)
        case .window(let window): lay(panel, over: window)
        }
    }

    private func cover(_ screen: NSRect, with panel: NSPanel) {
        leaveHost()
        // Above the Sinden tracking border, which sits at .screenSaver.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        view?.bottomCornerRadius = 0
        panel.setFrame(screen, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func lay(_ panel: NSPanel, over window: any GameOverlayHostWindow) {
        if host !== window {
            leaveHost()
            // First, as bringing the window forward reports a change of place.
            host = window
            awaitsKeyboard = true
            window.isUnderOverlay = true
            panel.level = window.level
            panel.collectionBehavior = .fullScreenAuxiliary
            view?.bottomCornerRadius = Self.windowCornerRadius
            window.addChildWindow(panel, ordered: .above)
            bringForward(window)
        }
        let content = window.contentRect(forFrameRect: window.frame)
        if panel.frame != content { panel.setFrame(content, display: true) }
        guard panel.isVisible else {
            awaitsKeyboard = true
            return
        }
        if awaitsKeyboard || window.isMainWindow {
            awaitsKeyboard = false
            if !panel.isKeyWindow { panel.makeKey() }
        }
    }

    private func leaveHost() {
        guard let host else { return }
        self.host = nil
        if let panel { host.removeChildWindow(panel) }
        host.isUnderOverlay = false
    }

    /// Out of the Dock, or from behind OmniEmu's other windows.
    private func bringForward(_ window: NSWindow) {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        } else {
            window.orderFront(nil)
            makeHostMain()
        }
    }

    private func makeHostMain() {
        // AppKit raises when a window that is not on the screen is made main.
        if let host, !host.isMainWindow, host.canBecomeMain { host.makeMain() }
    }

    /// Of a window with a plain title bar. AppKit does not tell, and the
    /// panel's own corners would stick out.
    private static var windowCornerRadius: CGFloat {
        if #available(macOS 26, *) { 16 } else { 10 }
    }
}
