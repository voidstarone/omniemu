import AppKit
import SindenHelperLib

/// Takes the keyboard without activating OmniEmu: activating would switch
/// away from a game in its own full screen Space.
private final class GameOverlayPanel: NSPanel {
    var onCommand: ((GameOverlayCommand) -> Void)?

    override var canBecomeKey: Bool { true }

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

/// Shows the overlay in a borderless panel covering the game's display.
@MainActor
final class GameOverlayPanelController: GameOverlayDisplaying {
    var onCommand: ((GameOverlayCommand) -> Void)?
    var onChoose: ((GameOverlayMenu.Item) -> Void)?

    private let artworkLoader: ArtworkImageLoader
    private var panel: NSPanel?
    private var view: GameOverlayView?
    private var clock: Timer?

    private let now: () -> Date

    init(artworkLoader: ArtworkImageLoader, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.artworkLoader = artworkLoader
    }

    func show(_ session: GameOverlaySession, menu: GameOverlayMenu) {
        hide()
        guard let screen = Self.screen(showing: session.pid) else { return }

        let view = GameOverlayView(session: session, items: menu.items)
        view.onChoose = { [weak self] in self?.onChoose?($0) }
        view.update(menu)
        view.updateTimes(now: now())
        self.view = view

        let panel = GameOverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above the Sinden tracking border, which sits at .screenSaver.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = view
        panel.setFrame(screen.frame, display: true)
        panel.onCommand = { [weak self] in self?.onCommand?($0) }
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel

        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                view?.updateTimes(now: self.now())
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

    func hide() {
        clock?.invalidate()
        clock = nil
        panel?.close()
        panel = nil
        view = nil
    }

    /// The display holding the game's window, else the main one.
    private static func screen(showing pid: Int32) -> NSScreen? {
        let bounds = SindenWindowTools.windowInfo(pid: pid)?.displayBounds
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.first { screen in
            guard let bounds, let id = screen.deviceDescription[screenNumber] as? CGDirectDisplayID else { return false }
            return CGDisplayBounds(id) == bounds
        } ?? NSScreen.main ?? NSScreen.screens.first
    }
}
