import Foundation

/// The time of a speedrun. It stands still while the game is not running at
/// all, and for each `RunHold` the user chose.
public struct RunTimer: Codable, Equatable, Sendable {
    public private(set) var seconds: Double
    public var isRunning: Bool

    /// - Parameter seconds: comes from files too, so nonsense counts as none.
    public init(seconds: Double = 0, isRunning: Bool = false) {
        self.seconds = seconds.isFinite ? max(seconds, 0) : 0
        self.isRunning = isRunning
    }

    /// The game ran for this long.
    public mutating func advance(by seconds: Double) {
        if isRunning, seconds.isFinite, seconds > 0 { self.seconds += seconds }
    }

    /// Time that turns out not to count.
    public mutating func takeBack(_ seconds: Double) {
        if isRunning, seconds.isFinite, seconds > 0 { self.seconds = max(self.seconds - seconds, 0) }
    }

    /// "1:02:03.45", or "2:03.45" in the first hour.
    public var text: String {
        // Frames add up to a hair less than whole hundredths.
        let hundredths = Int(min(seconds, 1e9) * 100 + 0.001)
        let (hours, minutes) = (hundredths / 6000).quotientAndRemainder(dividingBy: 60)
        let end = String(format: "%02d.%02d", hundredths / 100 % 60, hundredths % 100)
        return hours > 0 ? String(format: "%d:%02d:", hours, minutes) + end : "\(minutes):" + end
    }
}
