import Foundation

/// The time of a speedrun. It stands still while the game is not running at
/// all, and for each `RunHold` the user chose.
public struct RunTimer: Codable, Equatable, Sendable {
    public private(set) var seconds: Double
    public private(set) var isRunning: Bool
    /// How often it was started, also before it was last reset.
    public private(set) var starts: Int

    /// - Parameters:
    ///   - seconds: comes from files too, so nonsense counts as none.
    ///   - starts: a timer that runs or has time on it was started once at least.
    public init(seconds: Double = 0, isRunning: Bool = false, starts: Int = 0) {
        self.seconds = seconds.isFinite ? max(seconds, 0) : 0
        self.isRunning = isRunning
        self.starts = max(starts, isRunning || self.seconds > 0 ? 1 : 0)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            seconds: try values.decode(Double.self, forKey: .seconds),
            isRunning: try values.decode(Bool.self, forKey: .isRunning),
            // Files from before starts were counted have none.
            starts: try values.decodeIfPresent(Int.self, forKey: .starts) ?? 0
        )
    }

    public var isAtZero: Bool { seconds == 0 && !isRunning }

    /// Starts or stops it.
    public mutating func run(_ isRunning: Bool) {
        if isRunning, !self.isRunning, starts < .max { starts += 1 }
        self.isRunning = isRunning
    }

    /// Back to zero, and stopped. Its starts still count.
    public mutating func reset() {
        seconds = 0
        isRunning = false
    }

    /// The game ran for this long.
    public mutating func advance(by seconds: Double) {
        if isRunning, seconds.isFinite, seconds > 0 { self.seconds += seconds }
    }

    /// Time that turns out not to count.
    public mutating func takeBack(_ seconds: Double) {
        if isRunning, seconds.isFinite, seconds > 0 { self.seconds = max(self.seconds - seconds, 0) }
    }

    /// "1:02:03.45 (4)", or "2:03.45 (4)" in the first hour, with how often it
    /// was started in parentheses.
    public var text: String {
        // Frames add up to a hair less than whole hundredths.
        let hundredths = Int(min(seconds, 1e9) * 100 + 0.001)
        let (hours, minutes) = (hundredths / 6000).quotientAndRemainder(dividingBy: 60)
        let end = String(format: "%02d.%02d", hundredths / 100 % 60, hundredths % 100)
        return (hours > 0 ? String(format: "%d:%02d:", hours, minutes) : "\(minutes):") + end + " (\(starts))"
    }
}
