import Foundation

/// Policy for the chip strip's chevron paging: one press of a mouse-mode
/// gun delivers an OS click and a cursor trigger, and both would page the
/// strip. Activations landing within `window` seconds of the last accepted
/// one are treated as that duplicate and dropped.
///
/// A value type with the clock passed in, so the window is a named,
/// injectable decision instead of a constant buried in the view.
struct FilterPageScrollCoalescer: Equatable {
    /// Seconds after an accepted activation during which further ones are
    /// dropped. Zero or negative accepts every activation.
    let window: TimeInterval
    private var lastAccepted: TimeInterval = -.infinity

    init(window: TimeInterval) {
        self.window = window
    }

    /// One press's lifetime on a mouse-mode gun (click plus cursor trigger).
    static let mouseModeGunPress = FilterPageScrollCoalescer(window: 0.12)
    /// Every activation pages; for callers that already deliver exactly one
    /// activation per press.
    static let none = FilterPageScrollCoalescer(window: 0)

    /// True when the activation at `time` (monotonic seconds) should page
    /// the strip; records it as the last accepted activation.
    mutating func accept(at time: TimeInterval) -> Bool {
        guard window <= 0 || time - lastAccepted > window else { return false }
        lastAccepted = time
        return true
    }
}
