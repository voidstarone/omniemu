import AppKit

/// Keeps the pointer hidden and in place while the mouse plays.
@MainActor
protocol PointerLocking: AnyObject {
    /// - Parameter point: where the pointer waits, on the screen as AppKit
    ///   measures it.
    func lock(at point: CGPoint)
    func unlock()
}

@MainActor
final class PointerLockImpl: PointerLocking {
    private var isLocked = false

    func lock(at point: CGPoint) {
        guard !isLocked else { return }
        isLocked = true
        // Core Graphics counts down from the top of the main screen.
        CGWarpMouseCursorPosition(CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y))
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
    }

    func unlock() {
        guard isLocked else { return }
        isLocked = false
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    }
}
