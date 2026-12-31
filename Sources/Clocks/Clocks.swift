import Foundation

/// Tells the date and time, which the user may set.
public protocol DateClock: Sendable {
    var now: Date { get }
}

/// A clock a thread can wait on.
public protocol WaitingClock: DateClock {
    /// Blocks the thread.
    func sleep(for seconds: TimeInterval)
}

/// Tells the seconds since the Mac started, without its sleep. Input events
/// and frames carry the same time.
public protocol UptimeClock: Sendable {
    var now: TimeInterval { get }
}

// MARK: - The Mac's own

public struct DateClockImpl: WaitingClock {
    public init() {}

    public var now: Date { Date() }
    public func sleep(for seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}

public struct UptimeClockImpl: UptimeClock {
    public init() {}

    public var now: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000 }
}
