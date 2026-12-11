import Foundation

/// On-gun calibration: guns that store their own aim mapping and are
/// calibrated by shooting targets while the host tells the gun which target
/// was shot. Each gun family speaks its own protocol, so each is a backend;
/// the calibration screen depends only on these abstractions, and adding a
/// family means adding a backend to the registry, nothing else.

/// A bullseye, normalized screen position with a top-left origin.
public struct OnGunCalibrationTarget: Equatable, Sendable {
    public let name: String
    public let x: Double
    public let y: Double

    public init(name: String, x: Double, y: Double) {
        self.name = name
        self.x = x
        self.y = y
    }
}

public struct OnGunCalibrationTiming: Equatable, Sendable {
    /// Pause between the last shot and `save()`.
    public let saveDelay: TimeInterval
    /// How long the "saving" screen stays up after `save()`.
    public let savingDisplay: TimeInterval
    /// Unfinished sessions are aborted after this long.
    public let sessionTimeout: TimeInterval

    public init(saveDelay: TimeInterval, savingDisplay: TimeInterval, sessionTimeout: TimeInterval) {
        self.saveDelay = saveDelay
        self.savingDisplay = savingDisplay
        self.sessionTimeout = sessionTimeout
    }
}

public struct OnGunCalibrationError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// One gun's run through its backend's targets: `begin`, one
/// `recordShot` per target in order, then `save`. `abort` discards an
/// unsaved run and must leave the gun's stored calibration untouched.
/// `recordShot` and `save` throw when called out of that order (before
/// `begin`, after the run ended, a shot too many, a save too early);
/// `abort` is always safe.
public protocol OnGunCalibrationSession: AnyObject {
    var targets: [OnGunCalibrationTarget] { get }
    var timing: OnGunCalibrationTiming { get }
    /// Targets shot so far; `targets[shotsRecorded]` is the next one.
    var shotsRecorded: Int { get }
    func begin() throws
    func recordShot() throws
    func save() throws
    func abort()
}

public extension OnGunCalibrationSession {
    var isComplete: Bool { shotsRecorded >= targets.count }
    var currentTarget: OnGunCalibrationTarget? { isComplete ? nil : targets[shotsRecorded] }
}

/// A gun family's calibration protocol.
public protocol OnGunCalibrationBackend {
    /// Family name for the UI and logs, e.g. "RetroShooter".
    var name: String { get }
    /// The family's bullseyes in shot order; the first one is shown while
    /// waiting for a gun to start.
    var targets: [OnGunCalibrationTarget] { get }
    func supports(vendorID: Int, productID: Int) -> Bool
    func makeSession(vendorID: Int, productID: Int) throws -> OnGunCalibrationSession
}

/// Picks the backend for a gun; the first backend that supports it wins.
public struct OnGunCalibrationRegistry {
    private let backends: [OnGunCalibrationBackend]

    public init(backends: [OnGunCalibrationBackend]) {
        self.backends = backends
    }

    /// Every family Mamer can calibrate on the gun.
    public static func standard() -> OnGunCalibrationRegistry {
        OnGunCalibrationRegistry(backends: [RetroShooterCalibrationBackend()])
    }

    public func backend(vendorID: Int, productID: Int) -> OnGunCalibrationBackend? {
        backends.first { $0.supports(vendorID: vendorID, productID: productID) }
    }
}
