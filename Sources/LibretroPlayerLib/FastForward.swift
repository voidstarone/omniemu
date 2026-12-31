import Clocks

/// Runs a game as fast as the time between two pictures allows.
public struct FastForward {
    /// In seconds; leaves room to draw and to answer.
    static let budget = 0.010
    /// Enough to be fast, and few enough to see where it is.
    static let mostFrames = 20

    private let clock: UptimeClock

    public init(clock: UptimeClock) { self.clock = clock }

    public func run(while goesOn: () -> Bool, frame: () -> Void) {
        let end = clock.now + Self.budget
        for _ in 0 ..< Self.mostFrames where goesOn() && clock.now < end { frame() }
    }
}
