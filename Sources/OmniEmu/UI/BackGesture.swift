import AppKit

/// A screen the user can step back from.
@MainActor
protocol BackNavigating: AnyObject {
    var canGoBack: Bool { get }
    func goBack()
}

/// The ways back that have no menu item: Command-Left Arrow, and swiping
/// right with two fingers as in Safari.
@MainActor
struct BackGesture {
    /// The fingers are down and have not moved yet. What they do first
    /// decides: a scroll never turns into a swipe halfway.
    private var isUndecided = false

    /// Whether the key goes back. In text it moves to the start of the line.
    static func isBackKey(_ event: NSEvent, firstResponder: NSResponder?) -> Bool {
        event.type == .keyDown
            && event.keyCode == 123 // Left Arrow
            && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
            && !(firstResponder is NSText)
    }

    /// Whether fingers that start to move this way swipe back, rather than
    /// scroll up and down or towards what is on the right.
    static func isBackSwipe(deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        deltaX > 0 && deltaX > abs(deltaY)
    }

    /// Follows a swipe that `event` starts and calls `goBack` when the
    /// fingers complete it. False when it is not one, or when swiping between
    /// pages is off in System Settings.
    mutating func track(_ event: NSEvent, over view: @autoclosure () -> NSView?, goBack: @escaping @MainActor () -> Void) -> Bool {
        guard startsBackSwipe(phase: event.phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY),
              NSEvent.isSwipeTrackingFromScrollEventsEnabled, !Self.canScrollLeft(view()) else { return false }
        event.trackSwipeEvent(options: .lockDirection, dampenAmountThresholdMin: 0, max: 1) { _, phase, _, _ in
            // Cancelled when the fingers went back or not far enough.
            guard phase == .ended else { return }
            MainActor.assumeIsolated { goBack() }
        }
        return true
    }

    /// Only what fingers on a trackpad do has a phase; coasting has none.
    mutating func startsBackSwipe(phase: NSEvent.Phase, deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        if phase == .began { isUndecided = true }
        guard isUndecided, phase == .began || phase == .changed, deltaX != 0 || deltaY != 0 else { return false }
        isUndecided = false
        return Self.isBackSwipe(deltaX: deltaX, deltaY: deltaY)
    }

    /// Whether the row of pictures under the pointer has more on its left.
    static func canScrollLeft(_ view: NSView?) -> Bool {
        var next = view
        while let current = next {
            if let scroll = current as? NSScrollView, let document = scroll.documentView {
                let visible = scroll.documentVisibleRect
                if visible.width < document.frame.width - 1, visible.minX > document.frame.minX + 1 { return true }
            }
            next = current.superview
        }
        return false
    }
}
