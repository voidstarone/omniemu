import Foundation
import GunIdentity

/// RetroShooter guns (3A/3H: Retro Shooter pistol, MX24, RS3 Reaper),
/// reverse engineered from the vendor's Windows tool (RetroGun V40). Only
/// these guns understand this protocol.
public struct RetroShooterCalibrationBackend: OnGunCalibrationBackend {
    public static let vendorID = PhysicalGunIdentity.vendorID
    /// Vendor tool: `LightGun.GetPID` = 0x5750 + player (0...3). 0x5740...
    /// is the older firmware numbering from the manual. Wider than the
    /// guns Mamer classifies (players 3 and 4 included): see
    /// `PhysicalGunIdentity.onGunCalibrationProductIDs`.
    public static let productIDs: Set<Int> = PhysicalGunIdentity.onGunCalibrationProductIDs

    public let name = "RetroShooter"
    public var targets: [OnGunCalibrationTarget] { RetroShooterCalibrationSession.vendorTargets }
    private let makeLink: (Int) throws -> RetroShooterLink

    /// `makeLink` opens the calibration channel for a USB product ID; the
    /// default talks to the real gun.
    public init(makeLink: @escaping (Int) throws -> RetroShooterLink = { try RetroShooterLinkImpl(productID: $0) }) {
        self.makeLink = makeLink
    }

    public func supports(vendorID: Int, productID: Int) -> Bool {
        vendorID == Self.vendorID && Self.productIDs.contains(productID)
    }

    public func makeSession(vendorID: Int, productID: Int) throws -> OnGunCalibrationSession {
        guard supports(vendorID: vendorID, productID: productID) else {
            throw OnGunCalibrationError(String(format: "%04x:%04x is not a RetroShooter gun", vendorID, productID))
        }
        return RetroShooterCalibrationSession(link: try makeLink(productID))
    }
}

/// The vendor sequence: clean, point1...point4 (one per trigger pull on the
/// matching bullseye), save. The host sends no coordinates; the gun samples
/// its camera when each point command arrives. Abort sends `abort` then
/// clean, which discards the unsaved run.
public final class RetroShooterCalibrationSession: OnGunCalibrationSession {
    /// Bullseyes of the vendor tool (scene level0, 1920x1080 canvas: (0,0),
    /// (-768,432), (768,-432), (768,432) from the centre). The firmware
    /// assumes these positions when it computes its mapping.
    public static let vendorTargets: [OnGunCalibrationTarget] = [
        OnGunCalibrationTarget(name: "centre", x: 0.5, y: 0.5),
        OnGunCalibrationTarget(name: "upper left", x: 0.1, y: 0.1),
        OnGunCalibrationTarget(name: "lower right", x: 0.9, y: 0.9),
        OnGunCalibrationTarget(name: "upper right", x: 0.9, y: 0.1),
    ]

    public var targets: [OnGunCalibrationTarget] { Self.vendorTargets }
    public let timing = RetroShooterTiming.session
    public private(set) var shotsRecorded = 0
    private let link: RetroShooterLink
    private var active = false

    public init(link: RetroShooterLink) {
        self.link = link
    }

    public func begin() throws {
        try link.clean()
        shotsRecorded = 0
        active = true
    }

    /// Throws when no run is in progress (not begun, saved or aborted) or
    /// every bullseye was already shot — the same misuse `save()` rejects —
    /// so a caller can never believe a shot reached the gun when nothing
    /// was sent.
    public func recordShot() throws {
        guard active else {
            throw OnGunCalibrationError("shot outside a calibration run (begin first)")
        }
        guard let command = RetroShooterCommand.point(forShot: shotsRecorded) else {
            throw OnGunCalibrationError("shot after all four bullseyes were shot")
        }
        try link.send(command)
        shotsRecorded += 1
    }

    public func save() throws {
        guard active, isComplete else {
            throw OnGunCalibrationError("save before all four bullseyes were shot")
        }
        try link.send(.save)
        active = false
    }

    public func abort() {
        guard active else { return }
        active = false
        try? link.send(.abort)
        try? link.clean()
    }
}
