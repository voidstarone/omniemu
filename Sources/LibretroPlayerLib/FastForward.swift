/// Runs a game as fast as the time between two pictures allows.
public struct FastForward {
    /// In seconds; leaves room to draw and to answer.
    static let budget = 0.010
    /// Enough to be fast, and few enough to see where it is.
    static let mostFrames = 20

    private let now: () -> Double

    public init(now: @escaping () -> Double) { self.now = now }

    public func run(while goesOn: () -> Bool, frame: () -> Void) {
        let end = now() + Self.budget
        for _ in 0 ..< Self.mostFrames where goesOn() && now() < end { frame() }
    }
}
