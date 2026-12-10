import Foundation

/// Commands of the RetroShooter (3A/3H: Retro Shooter pistol, MX24, RS3
/// Reaper) on-gun crosshair calibration. RetroShooter-only: other gun
/// families calibrate differently and get their own backend, as sent by
/// the vendor's Windows tool (RetroGun V40: `ReadWriteConfig.commSoft`,
/// `ReadWriteConfig.CalibrateLightgun`). The host never sends
/// coordinates: when a point command arrives the gun samples its own
/// camera, and `save` makes the firmware compute and store the mapping.
public enum RetroShooterCommand: UInt8, CaseIterable, Sendable {
    /// Leaves calibration and discards the unsaved session.
    case abort = 0xBA
    /// Trigger pulled on bullseye 1 (centre).
    case point1 = 0xB0
    /// Bullseye 2 (upper left).
    case point2 = 0xB2
    /// Bullseye 3 (lower right).
    case point3 = 0xB4
    /// Bullseye 4 (upper right).
    case point4 = 0xB6
    /// Stores the four sampled points ("Crosshair Setting Saving").
    case save = 0xB8

    /// Point commands in shot order.
    public static let points: [RetroShooterCommand] = [.point1, .point2, .point3, .point4]

    /// Command for the zero-based shot index, nil past the fourth shot.
    public static func point(forShot index: Int) -> RetroShooterCommand? {
        points.indices.contains(index) ? points[index] : nil
    }
}

/// Timing of the vendor tool.
enum RetroShooterTiming {
    /// `Sleep(10)` after every request in the vendor hidapi.dll.
    static let interSymbolDelay: TimeInterval = 0.010
    /// Vendor tool: `WaitForSeconds(0.3f)` before `save`, "Crosshair
    /// Setting Saving" for 3 s, and a 30 s session timeout.
    static let session = OnGunCalibrationTiming(saveDelay: 0.3, savingDisplay: 3, sessionTimeout: 30)
}
