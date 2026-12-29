import AppKit

/// Keeps gun aim from dragging the macOS pointer. Guns are absolute mice,
/// so macOS moves the system cursor on every report; this warps it back
/// to a fixed, out-of-the-way point on the primary screen's right edge
/// (clear of hot corners, menu bar and dock). The warp is skipped when the
/// cursor already sits at the pin point, so gun reports only warp when
/// something actually moved the cursor and a trackpad can retake it
/// between gun movements.
@MainActor
final class SystemCursorPinner {
    /// Where the system cursor is right now, in Quartz global coordinates;
    /// nil when it cannot be read. Injected so the pin decision never
    /// depends on remembered state.
    private let currentCursorLocation: () -> CGPoint?

    init(currentCursorLocation: @escaping () -> CGPoint?) {
        self.currentCursorLocation = currentCursorLocation
    }

    func pinIfNeeded() {
        // NSScreen.main is the key-window screen, not the primary display;
        // use the primary screen so the pin point is stable.
        guard let screen = NSScreen.screens.first else { return }
        let point = CursorPinPolicy.pinPoint(primaryScreenFrame: screen.frame)
        guard CursorPinPolicy.shouldWarp(current: currentCursorLocation(), pin: point) else { return }
        CGWarpMouseCursorPosition(point)
    }
}
