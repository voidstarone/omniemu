import AppKit

/// Owns one `NSCursor.hide()`. AppKit counts hides, and each must be
/// balanced by an `unhide()`, so hiding on every tick leaves the cursor
/// hidden after the owner thinks it has shown it again.
@MainActor
protocol CursorVisibility: AnyObject {
    var isHidden: Bool { get }
    /// Hides or shows the cursor. Idempotent: the hide count never moves
    /// past the one hide this object holds.
    func setHidden(_ hidden: Bool)
    /// Hides the cursor again after something outside AppKit's count
    /// revealed it (absolute-mouse guns do on every report), without
    /// changing the count.
    func reassert()
}

@MainActor
final class CursorVisibilityImpl: CursorVisibility {
    private(set) var isHidden = false

    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        if hidden {
            NSCursor.hide()
        } else {
            NSCursor.unhide()
        }
    }

    func reassert() {
        guard isHidden else { return }
        // Hide then unhide: the count returns to the one held hide, and the
        // cursor stays hidden throughout, so no flicker.
        NSCursor.hide()
        NSCursor.unhide()
    }
}

/// Decides whether the cabinet hides the system cursor. The pointer must
/// stay usable at the top of the screen, where macOS reveals the menu bar
/// and title bar controls of a full-screen window, and while a menu is open.
enum CabinetCursorPolicy {
    /// - Parameters:
    ///   - mouse: pointer location in screen coordinates.
    ///   - screenFrame: frame of the cabinet's screen.
    ///   - revealBand: height of the strip at the top of the screen where
    ///     the menu bar and title bar appear.
    ///   - menuTracking: a menu is open.
    static func shouldHide(mouse: NSPoint, screenFrame: NSRect, revealBand: CGFloat, menuTracking: Bool) -> Bool {
        guard !menuTracking, NSMouseInRect(mouse, screenFrame, false) else { return false }
        return mouse.y < screenFrame.maxY - revealBand
    }

    /// Menu bar plus a standard title bar: the strip a full-screen window
    /// reveals when the pointer reaches the top edge.
    @MainActor
    static var revealBand: CGFloat {
        let menuBar = NSApp.mainMenu?.menuBarHeight ?? 0
        let titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height
        return max(menuBar, 24) + titleBar
    }
}
