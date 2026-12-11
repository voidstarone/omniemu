import Foundation

/// Which guns ended up calibrated in one showing of the calibration
/// screen. A gun counts only when its `save()` succeeded: a run whose save
/// failed stored nothing on the gun, so it must neither show as
/// calibrated nor make the round report a saved calibration.
public struct OnGunCalibrationRound: Equatable, Sendable {
    /// USB product IDs of the guns whose calibration was saved.
    public private(set) var completedPIDs: Set<Int32> = []

    public init() {}

    /// True once any gun saved a calibration in this round.
    public var savedAny: Bool { !completedPIDs.isEmpty }

    public func isCompleted(_ pid: Int32) -> Bool { completedPIDs.contains(pid) }

    /// Records the end of a gun's run. `saved` is whether the session's
    /// `save()` returned without throwing; a failed save leaves the gun
    /// uncalibrated, so its turn comes up again.
    public mutating func runEnded(pid: Int32, saved: Bool) {
        guard saved else { return }
        completedPIDs.insert(pid)
    }
}
