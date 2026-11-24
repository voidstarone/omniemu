import Foundation

/// One gun's run through the calibration target sequence. Pure state
/// machine with no AppKit or HID references, so the target order and
/// progression are unit-testable.
///
/// The sequence mirrors the official Retro Shooter crosshair setting:
/// shoot four bullseyes in order — center, upper-left corner, lower-right
/// corner, upper-right corner (Retro Shooter User Manual 2025 §4.2.2).
public struct CalibrationSession: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case center
        case upperLeft
        case lowerRight
        case upperRight
    }

    /// Fixed order the manual prescribes.
    public static let sequence: [Target] = [.center, .upperLeft, .lowerRight, .upperRight]

    /// Index of the target waiting to be shot; past the end when complete.
    public private(set) var currentIndex: Int

    public init(currentIndex: Int = 0) {
        self.currentIndex = currentIndex
    }

    public var isComplete: Bool { currentIndex >= Self.sequence.count }

    /// The bullseye currently waiting for a shot, nil once complete.
    public var currentTarget: Target? {
        guard !isComplete else { return nil }
        return Self.sequence[currentIndex]
    }

    /// Number of targets already shot.
    public var shotsRecorded: Int { currentIndex }

    /// Records a trigger pull. Returns true when the session completed
    /// with this shot. Extra shots after completion are ignored.
    @discardableResult
    public mutating func recordShot() -> Bool {
        guard !isComplete else { return false }
        currentIndex += 1
        return isComplete
    }

    /// Normalized position of a target, top-left origin, 0...1. Corner
    /// targets sit inset from the screen edges so the gun's camera can
    /// frame them together with the corner IR LEDs.
    public static func position(of target: Target) -> (x: Double, y: Double) {
        switch target {
        case .center: return (0.5, 0.5)
        case .upperLeft: return (0.12, 0.12)
        case .lowerRight: return (0.88, 0.88)
        case .upperRight: return (0.88, 0.12)
        }
    }
}
