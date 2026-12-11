import CoreGraphics
import Foundation

/// Drops the duplicate activations one physical press produces. A mouse-mode
/// gun fires twice per pull (the OS synthesizes a click while the HID record
/// arms its own trigger, and some guns expose two HID interfaces), so a
/// second press that matches the last accepted one within `window` seconds
/// is a duplicate. Value type with an injected clock so the timing is
/// unit-testable.
struct PressCoalescer<Press> {
    /// How long after an accepted press a matching one counts as its echo.
    let window: TimeInterval
    private let isDuplicate: (_ press: Press, _ accepted: Press) -> Bool
    private let clock: () -> TimeInterval
    private var last: (press: Press, time: TimeInterval)?

    init(
        window: TimeInterval,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        isDuplicate: @escaping (_ press: Press, _ accepted: Press) -> Bool
    ) {
        self.window = window
        self.clock = clock
        self.isDuplicate = isDuplicate
    }

    /// Returns true when `press` is new and should be handled, recording it
    /// as the reference for later echoes. Returns false (recording nothing)
    /// for a duplicate.
    ///
    /// `time` is when the press physically happened (an event or HID report
    /// timestamp, in seconds of system uptime). Pass it whenever the input
    /// carries one: a handler that stalls the main thread (a grid reload, a
    /// panel rebuild) delays the echo's delivery well past `window`, but not
    /// its timestamp. Without it the injected clock stands in.
    mutating func accept(_ press: Press, at time: TimeInterval? = nil) -> Bool {
        let now = time ?? clock()
        if let last, now - last.time < window, isDuplicate(press, last.press) {
            return false
        }
        last = (press, now)
        return true
    }
}

extension PressCoalescer where Press == CGPoint {
    /// Presses count as echoes when they land within `radius` points of the
    /// last accepted press on both axes.
    static func nearby(
        window: TimeInterval,
        radius: CGFloat,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) -> PressCoalescer<CGPoint> {
        PressCoalescer(window: window, clock: clock) { press, accepted in
            abs(press.x - accepted.x) < radius && abs(press.y - accepted.y) < radius
        }
    }
}

extension PressCoalescer where Press: Equatable {
    /// Presses count as echoes when they equal the last accepted press.
    static func identical(
        window: TimeInterval,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) -> PressCoalescer<Press> {
        PressCoalescer(window: window, clock: clock) { press, accepted in press == accepted }
    }
}
