import AppKit
import SindenHelperLib

/// A window the overlay can lie over.
@MainActor
protocol GameOverlayHostWindow: NSWindow {
    /// The overlay lies over the window and has its keyboard, which a click
    /// on the title bar must not take away.
    var isUnderOverlay: Bool { get set }
}

/// What the overlay covers.
enum GameOverlayPlace {
    /// All of a display, given as its frame.
    case screen(NSRect)
    /// The window below its title bar.
    case window(any GameOverlayHostWindow)
}

/// Knows where a game is shown, and so where its overlay goes.
@MainActor
protocol GameOverlayPlacing: AnyObject {
    /// Called when the place may be another, or has moved or changed size.
    var onOverlayPlaceChange: (() -> Void)? { get set }
    /// Nil when this does not know the game.
    func overlayPlace(forGame pid: Int32) -> GameOverlayPlace?
}

/// Lays the overlay over the game's window where that is known, and
/// otherwise over the whole display the game is on.
@MainActor
final class GameOverlayPlacingImpl: GameOverlayPlacing {
    private let windows: GameOverlayPlacing
    private let screenFrame: @MainActor (_ pid: Int32) -> NSRect?

    init(windows: GameOverlayPlacing, screenFrame: @escaping @MainActor (_ pid: Int32) -> NSRect?) {
        self.windows = windows
        self.screenFrame = screenFrame
    }

    var onOverlayPlaceChange: (() -> Void)? {
        get { windows.onOverlayPlaceChange }
        set { windows.onOverlayPlaceChange = newValue }
    }

    func overlayPlace(forGame pid: Int32) -> GameOverlayPlace? {
        windows.overlayPlace(forGame: pid) ?? screenFrame(pid).map(GameOverlayPlace.screen)
    }

    /// The display holding the game's window, else the main one.
    static func frameOfScreen(showing pid: Int32) -> NSRect? {
        let bounds = SindenWindowTools.windowInfo(pid: pid)?.displayBounds
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { screen in
            guard let bounds, let id = screen.deviceDescription[screenNumber] as? CGDirectDisplayID else { return false }
            return CGDisplayBounds(id) == bounds
        } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.frame
    }
}
