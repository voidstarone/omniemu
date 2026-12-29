import Foundation

/// USB identity of the physical RetroShooter light guns: the one place the
/// Swift targets (app, calibration libraries, watchdog daemon, CLI tools)
/// read vendor and product ids from. The OmniEmuGunHID driver extension
/// cannot import Swift, so it keeps its own copy in OmniEmuGunHIDShared.h
/// and Info.plist; `GunIdentityDriftTests` asserts the two agree.
///
/// Pure data: Foundation only, no IOKit, no dependencies, so every target
/// (including the root watchdog daemon) can link it.
public enum PhysicalGunIdentity {
    /// USB vendor id of the RetroShooter guns (STMicroelectronics, the
    /// guns' microcontroller vendor). The OmniEmuGunHID virtual mouse and
    /// stick reuse it (`VirtualGunIdentity.vendorID`).
    public static let vendorID = 0x0483

    // MARK: - Product ids

    /// RS3 Reaper player-1 gun. VERIFIED on the cabinet (gun-buttons
    /// probe, 2026-11-25).
    public static let reaperPlayer1ProductID = 0x5750
    /// RS3 Reaper player-2 gun. VERIFIED on the cabinet.
    public static let reaperPlayer2ProductID = 0x5751
    /// Player-1 numbering the Retro Shooter manual documents (older
    /// firmware). Not observed on hardware.
    public static let manualPlayer1ProductID = 0x5740
    /// Player-2 numbering the manual documents. Not observed on hardware.
    public static let manualPlayer2ProductID = 0x5741

    /// Players per numbering block in the vendor tool: `LightGun.GetPID`
    /// is block base + player index (0...3).
    private static let vendorToolPlayerCount = 4

    // MARK: - Named sets
    //
    // The consumers do NOT agree on which product ids are "a gun". Each
    // set below is exactly what one group of consumers matched before
    // this module existed; they are kept apart on purpose (no behaviour
    // change) and the disagreements are listed as open questions.

    /// The guns the OmniEmuGunHID driver extension claims: its
    /// `OmniEmuGunRealDevice` personalities and slot map know only the two
    /// verified cabinet PIDs.
    public static let dextClaimedProductIDs: Set<Int> = [
        reaperPlayer1ProductID, reaperPlayer2ProductID,
    ]

    /// What OmniEmu classifies as an RS3 Reaper (`GunModel.rs3ReaperPIDs`,
    /// `GunModel.seizedPIDs`, the recoil driver's serial scan) and what
    /// the watchdog daemon counts as "a gun is plugged in": the verified
    /// cabinet PIDs plus the manual's numbering.
    ///
    /// OPEN QUESTION: `GunModel.seizedPIDs` is documented as "guns the
    /// dext claims", yet the dext claims only `dextClaimedProductIDs`. A
    /// gun enumerating as 0x5740/0x5741 would be treated as seized by the
    /// app while the dext leaves it alone.
    public static let rs3ReaperProductIDs: Set<Int> = dextClaimedProductIDs.union([
        manualPlayer1ProductID, manualPlayer2ProductID,
    ])

    /// What the on-gun calibration protocol accepts: four players in both
    /// numbering blocks (0x5740...0x5743 and 0x5750...0x5753), as the
    /// vendor's Windows tool does.
    ///
    /// OPEN QUESTION: players 3 and 4 (0x5742/0x5743/0x5752/0x5753) can
    /// be calibrated on-gun but are `.unknown` to `GunModel`, invisible to
    /// the watchdog and unclaimed by the dext. Unify once 4-player
    /// hardware has been seen.
    public static let onGunCalibrationProductIDs: Set<Int> = Set(
        [manualPlayer1ProductID, reaperPlayer1ProductID].flatMap { base in
            (0..<vendorToolPlayerCount).map { base + $0 }
        }
    )

    /// Whether a device is one of the guns, whichever of its interfaces it is:
    /// they also register as keyboards, and their driver adds mice.
    @Sendable public static func isGun(vendorID: Int, productID: Int) -> Bool {
        vendorID == self.vendorID
            && (onGunCalibrationProductIDs.contains(productID) || VirtualGunIdentity.mouseProductIDs.contains(productID))
    }

    // MARK: - Player

    /// Player number (1 or 2) an RS3 Reaper product id implies: the "1"
    /// guns (0x5750, manual's 0x5740) are player 1, the "2" guns (0x5751,
    /// 0x5741) player 2. Nil for anything outside `rs3ReaperProductIDs`
    /// (including the player 3/4 ids of `onGunCalibrationProductIDs`,
    /// which no consumer maps to a player today).
    public static func reaperPlayer(forProductID productID: Int) -> Int? {
        switch productID {
        case reaperPlayer1ProductID, manualPlayer1ProductID: return 1
        case reaperPlayer2ProductID, manualPlayer2ProductID: return 2
        default: return nil
        }
    }
}
