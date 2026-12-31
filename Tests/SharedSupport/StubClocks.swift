import Clocks
import Foundation

/// Tells whatever date the test says it is.
struct StubDateClock: DateClock, @unchecked Sendable {
    let read: () -> Date

    init(_ read: @escaping () -> Date) { self.read = read }

    var now: Date { read() }
}

struct StubUptimeClock: UptimeClock, @unchecked Sendable {
    let read: () -> TimeInterval

    init(_ read: @escaping () -> TimeInterval) { self.read = read }

    var now: TimeInterval { read() }
}

/// Tells the real time and never holds anyone up.
struct StubWaitingClock: WaitingClock {
    var now: Date { Date() }
    func sleep(for seconds: TimeInterval) {}
}
