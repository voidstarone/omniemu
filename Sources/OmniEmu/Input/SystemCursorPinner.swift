import CoreGraphics

/// Puts the system cursor out of the way.
@MainActor
protocol CursorPinning {
    func pinIfNeeded()
}

/// Keeps gun aim from dragging the macOS pointer. Guns are absolute mice,
/// so macOS moves the system cursor on every report; this warps it back
/// to a fixed, out-of-the-way point on the primary screen's right edge
/// (clear of hot corners, menu bar and dock). The warp is skipped when the
/// cursor already sits at the pin point, so gun reports only warp when
/// something actually moved the cursor and a trackpad can retake it
/// between gun movements.
@MainActor
final class SystemCursorPinnerImpl: CursorPinning {
    /// Where the system cursor is right now, in Quartz global coordinates;
    /// nil when it cannot be read. Injected so the pin decision never
    /// depends on remembered state.
    private let currentCursorLocation: () -> CGPoint?

    /// The primary display's, not that of the key window's screen, so that the
    /// pin point is stable; nil without a display.
    private let primaryScreenFrame: () -> CGRect?
    private let warp: (CGPoint) -> Void

    init(
        currentCursorLocation: @escaping () -> CGPoint?, primaryScreenFrame: @escaping () -> CGRect?, warp: @escaping (CGPoint) -> Void
    ) {
        self.currentCursorLocation = currentCursorLocation
        self.primaryScreenFrame = primaryScreenFrame
        self.warp = warp
    }

    func pinIfNeeded() {
        guard let frame = primaryScreenFrame() else { return }
        let point = CursorPinPolicy.pinPoint(primaryScreenFrame: frame)
        guard CursorPinPolicy.shouldWarp(current: currentCursorLocation(), pin: point) else { return }
        warp(point)
    }
}
