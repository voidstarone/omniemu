/// Decides how many game frames to run on each display refresh.
///
/// A game rate within 1% of a whole fraction or multiple of the display's
/// (NES 60.1 on a 60 or 120 Hz screen) runs in lockstep with it, so motion
/// has no periodic hitch; audio is stretched by the same amount. Other rates
/// (PAL 50 on 60 Hz) keep their exact speed and repeat frames as needed.
public struct FramePacer: Sendable {
    private static let lockTolerance = 0.01
    /// The most refreshes one tick stands for. A game that was frozen or
    /// fell behind continues from where it was instead of racing to catch up.
    private static let maximumRefreshes = 4.0

    public var framesPerSecond: Double
    /// How fast the game runs compared with its own rate.
    public private(set) var speed = 1.0
    private var owed = 0.0
    private var lastTimestamp: Double?

    public init(framesPerSecond: Double) {
        self.framesPerSecond = framesPerSecond
    }

    /// `timestamp` and `refreshInterval` are in seconds.
    public mutating func framesToRun(at timestamp: Double, refreshInterval: Double) -> Int {
        guard refreshInterval > 0, framesPerSecond > 0 else { return 0 }
        let elapsed = lastTimestamp.map { (timestamp - $0) / refreshInterval } ?? 1
        lastTimestamp = timestamp
        let refreshes = min(max(elapsed.rounded(), 1), Self.maximumRefreshes)

        let exact = refreshInterval * framesPerSecond
        let locked = Self.lockedRate(near: exact)
        speed = locked / exact
        owed += locked * refreshes
        // The margin absorbs rounding: three thirds must make one frame.
        let frames = (owed + 1e-6).rounded(.down)
        owed = max(0, owed - frames)
        return Int(frames)
    }

    private static func lockedRate(near framesPerRefresh: Double) -> Double {
        let candidate = framesPerRefresh >= 1
            ? framesPerRefresh.rounded()
            : 1 / (1 / framesPerRefresh).rounded()
        return abs(candidate / framesPerRefresh - 1) <= lockTolerance ? candidate : framesPerRefresh
    }
}
