import XCTest
import GunIdentity
import GunCalibrationLib
import GunWatchdogLib
import OnGunCalibrationLib
@testable import OmniEmu

/// Pins the `GunIdentity` module's values and, per consumer, the exact
/// vendor / product-id set each one matched before the tables moved into
/// the module. The literals here are the specification: a change to the
/// module that alters what any consumer matches must fail a test.
final class GunIdentityTests: XCTestCase {
    // MARK: - Physical guns

    func testVendorAndVerifiedReaperProductIDs() {
        XCTAssertEqual(PhysicalGunIdentity.vendorID, 0x0483)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer1ProductID, 0x5750)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer2ProductID, 0x5751)
    }

    func testNamedProductIDSets() {
        XCTAssertEqual(PhysicalGunIdentity.dextClaimedProductIDs, [0x5750, 0x5751])
        XCTAssertEqual(PhysicalGunIdentity.rs3ReaperProductIDs, [0x5740, 0x5741, 0x5750, 0x5751])
        XCTAssertEqual(PhysicalGunIdentity.onGunCalibrationProductIDs,
                       [0x5740, 0x5741, 0x5742, 0x5743, 0x5750, 0x5751, 0x5752, 0x5753])
    }

    func testReaperPlayerFollowsTheProductID() {
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: 0x5750), 1)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: 0x5740), 1)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: 0x5751), 2)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: 0x5741), 2)
        // Players 3/4 exist for on-gun calibration only; no player rule.
        XCTAssertNil(PhysicalGunIdentity.reaperPlayer(forProductID: 0x5752))
        XCTAssertNil(PhysicalGunIdentity.reaperPlayer(forProductID: 0x6001))
    }

    // MARK: - Virtual devices

    func testVirtualMouseAndStickProductIDsPerSlot() {
        XCTAssertEqual(VirtualGunIdentity.slots, 1...2)
        XCTAssertEqual(VirtualGunIdentity.vendorID, 0x0483)
        XCTAssertEqual(VirtualGunIdentity.mouseProductID(slot: 1), 0x6001)
        XCTAssertEqual(VirtualGunIdentity.mouseProductID(slot: 2), 0x6002)
        XCTAssertEqual(VirtualGunIdentity.stickProductID(slot: 1), 0x6011)
        XCTAssertEqual(VirtualGunIdentity.stickProductID(slot: 2), 0x6012)
        XCTAssertNil(VirtualGunIdentity.mouseProductID(slot: 0))
        XCTAssertNil(VirtualGunIdentity.mouseProductID(slot: 3))
        XCTAssertNil(VirtualGunIdentity.stickProductID(slot: 0))
        XCTAssertNil(VirtualGunIdentity.stickProductID(slot: 3))
        XCTAssertEqual(VirtualGunIdentity.mouseProductIDs, [0x6001, 0x6002])
        XCTAssertEqual(VirtualGunIdentity.stickProductIDs, [0x6011, 0x6012])
    }

    func testVirtualPadIdentityAndGamePadNumbers() {
        XCTAssertEqual(VirtualGunIdentity.padVendorID, 0x045E)
        XCTAssertEqual(VirtualGunIdentity.padProductID, 0x028E)
        XCTAssertEqual(VirtualGunIdentity.deviceVersionNumber, 0x0200)
        XCTAssertEqual(VirtualGunIdentity.firstGamePadNumber, 9)
        XCTAssertEqual(VirtualGunIdentity.gamePadNumber(slot: 1), 9)
        XCTAssertEqual(VirtualGunIdentity.gamePadNumber(slot: 2), 10)
    }

    func testAxisMaximumAndCalibrationReportID() {
        XCTAssertEqual(VirtualGunIdentity.axisMaximum, 4095)
        XCTAssertEqual(VirtualGunIdentity.calibrationFeatureReportID, 2)
    }

    // MARK: - Consumers keep their exact sets

    func testGunModelSetsAreUnchanged() {
        XCTAssertEqual(GunModel.retroShooterPIDs, [])
        XCTAssertEqual(GunModel.rs3ReaperPIDs, [0x5740, 0x5741, 0x5750, 0x5751])
        XCTAssertEqual(GunModel.virtualGunMousePIDs, [0x6001, 0x6002])
        XCTAssertEqual(GunModel.virtualGunStickPIDs, [0x6011, 0x6012])
        XCTAssertEqual(GunModel.virtualPIDs, [0x6001, 0x6002, 0x6011, 0x6012])
        XCTAssertEqual(GunModel.seizedPIDs, [0x5740, 0x5741, 0x5750, 0x5751])
        XCTAssertEqual(RS3ReaperProfile.vendorID, 0x0483)
    }

    func testGunModelDerivationsAgreeWithTheDescriptorTable() {
        XCTAssertEqual(GunModel.descriptors.count, 8)
        XCTAssertEqual(Set(GunModel.descriptors.map(\.productID)).count, GunModel.descriptors.count,
                       "product ids are unique across descriptors")
        for descriptor in GunModel.descriptors {
            let pid = descriptor.productID
            XCTAssertEqual(GunModel.classify(pid: pid), descriptor.model)
            XCTAssertEqual(GunModel.productPlayer(pid: pid), descriptor.player)
            XCTAssertEqual(GunModel.virtualSlot(pid: pid), descriptor.isVirtual ? descriptor.player : nil)
            XCTAssertEqual(descriptor.model.isPhysicalGun, !descriptor.isVirtual)
            XCTAssertEqual(descriptor.vendorID, 0x0483)
        }
    }

    func testGunModelProductPlayerIsUnchanged() {
        XCTAssertEqual(GunModel.productPlayer(pid: 0x5740), 1)
        XCTAssertEqual(GunModel.productPlayer(pid: 0x5750), 1)
        XCTAssertEqual(GunModel.productPlayer(pid: 0x5741), 2)
        XCTAssertEqual(GunModel.productPlayer(pid: 0x5751), 2)
        XCTAssertEqual(GunModel.productPlayer(pid: 0x6001), 1)
        XCTAssertEqual(GunModel.productPlayer(pid: 0x6012), 2)
        XCTAssertNil(GunModel.productPlayer(pid: 0x5752))
        XCTAssertNil(GunModel.productPlayer(pid: 0x028E))
        XCTAssertNil(GunModel.productPlayer(pid: 0x1234))
    }

    /// `.retroShooter` has no product id: nothing classifies as it, yet it
    /// still counts as a physical gun and keeps its display name.
    func testRetroShooterModelIsUnreachableButStillPhysical() {
        XCTAssertFalse(GunModel.descriptors.contains { $0.model == .retroShooter })
        XCTAssertTrue(GunModel.retroShooter.isPhysicalGun)
        XCTAssertEqual(GunModel.retroShooter.displayName, "Retro Shooter")
        XCTAssertFalse(GunModel.unknown.isPhysicalGun)
    }

    func testWatchdogCountsTheReaperSetAsGunsPresent() {
        XCTAssertEqual(GunWatchdogCore.physicalGunPIDs, [0x5740, 0x5741, 0x5750, 0x5751])
    }

    func testOnGunCalibrationAcceptsFourPlayersInBothNumberings() {
        XCTAssertEqual(RetroShooterCalibrationBackend.vendorID, 0x0483)
        XCTAssertEqual(RetroShooterCalibrationBackend.productIDs,
                       Set(0x5740...0x5743).union(0x5750...0x5753))
        XCTAssertEqual(RetroShooterUSBLocator.vendorID, 0x0483)
        let backend = RetroShooterCalibrationBackend { _ in throw OnGunCalibrationError("unused") }
        XCTAssertTrue(backend.supports(vendorID: 0x0483, productID: 0x5753))
        XCTAssertFalse(backend.supports(vendorID: 0x0483, productID: 0x5754))
        XCTAssertFalse(backend.supports(vendorID: 0x045E, productID: 0x5750))
    }

    func testRecoilDriverScansTheReaperSet() {
        XCTAssertEqual(RS3ReaperDriver.vendorID, 0x0483)
        XCTAssertEqual(RS3ReaperDriver.productIDs, [0x5740, 0x5741, 0x5750, 0x5751])
        XCTAssertEqual(RS3ReaperDriver(scanner: NoSerialPorts(), makeSerial: { FakeSerialPort() }).baudRate, 115200)
    }
}
