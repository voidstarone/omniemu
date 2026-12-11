import CoreGraphics

/// Decides whether the system cursor must be warped back to the pin point.
/// The decision compares the cursor's live location with the pin point; it
/// keeps no memory of earlier warps, so a cursor a gun report dragged away
/// is pinned again every time, not just once per tracking session.
enum CursorPinPolicy {
    /// Distance (points, per axis) within which the cursor counts as
    /// already pinned; absorbs the rounding the window server applies to
    /// warped positions.
    static let tolerance: CGFloat = 1

    /// Distance of the pin point from the primary screen's right edge.
    static let edgeInset: CGFloat = 16

    /// The pin point for a primary screen frame, in Quartz global
    /// coordinates (origin at the primary screen's top-left): just inside
    /// the right edge, vertically centred.
    static func pinPoint(primaryScreenFrame frame: CGRect) -> CGPoint {
        CGPoint(x: frame.maxX - edgeInset, y: frame.height / 2)
    }

    /// True when the cursor is not at the pin point. An unreadable
    /// location warps too: pinning twice is harmless, never pinning lets
    /// the gun drag the pointer.
    static func shouldWarp(current: CGPoint?, pin: CGPoint) -> Bool {
        guard let current else { return true }
        return abs(current.x - pin.x) > tolerance || abs(current.y - pin.y) > tolerance
    }
}
