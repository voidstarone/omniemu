import XCTest
import GunCalibrationLib
@testable import OmniEmu

final class PointerAttachPolicyTests: XCTestCase {
    private let mousePrimaryUsage = 2
    private let gamepadPrimaryUsage = 5

    func testGamepadIsRejected() {
        XCTAssertEqual(PointerAttachPolicy.interfaceRejection(primaryUsage: gamepadPrimaryUsage, locationID: nil,
                                                              trackedLocationIDs: []), .gamepad)
    }

    func testSecondInterfaceOfTrackedDeviceIsRejected() {
        XCTAssertEqual(PointerAttachPolicy.interfaceRejection(primaryUsage: mousePrimaryUsage, locationID: 0x1410_0000,
                                                              trackedLocationIDs: [nil, 0x1410_0000]),
                       .duplicateInterface)
    }

    func testOtherLocationIsAccepted() {
        XCTAssertNil(PointerAttachPolicy.interfaceRejection(primaryUsage: mousePrimaryUsage, locationID: 0x1420_0000,
                                                            trackedLocationIDs: [0x1410_0000]))
    }

    /// A device without a location can never be deduped, even when other
    /// tracked devices have none either.
    func testDeviceWithoutLocationIsNeverADuplicate() {
        XCTAssertNil(PointerAttachPolicy.interfaceRejection(primaryUsage: mousePrimaryUsage, locationID: nil,
                                                            trackedLocationIDs: [nil, 0x1410_0000]))
    }

    func testRealGunRejectedOnlyInDaemonMode() throws {
        let realGun = try XCTUnwrap(GunModel.seizedPIDs.first)
        XCTAssertEqual(PointerAttachPolicy.gunRejection(pid: realGun, ignoreRealGunPIDs: true), .daemonSeizedGun)
        XCTAssertNil(PointerAttachPolicy.gunRejection(pid: realGun, ignoreRealGunPIDs: false))
    }

    func testVirtualStickAlwaysRejected() throws {
        let stick = try XCTUnwrap(GunModel.virtualGunStickPIDs.first)
        XCTAssertEqual(PointerAttachPolicy.gunRejection(pid: stick, ignoreRealGunPIDs: false), .virtualGunStick)
        XCTAssertEqual(PointerAttachPolicy.gunRejection(pid: stick, ignoreRealGunPIDs: true), .virtualGunStick)
    }

    func testVirtualMouseAndUnknownDevicesAccepted() throws {
        let virtualMouse = try XCTUnwrap(GunModel.virtualGunMousePIDs.first)
        XCTAssertNil(PointerAttachPolicy.gunRejection(pid: virtualMouse, ignoreRealGunPIDs: true))
        XCTAssertNil(PointerAttachPolicy.gunRejection(pid: 0x7FFF_0001, ignoreRealGunPIDs: true))
    }

    func testIsGunCoversRealGunsAndVirtualMiceOnly() throws {
        XCTAssertTrue(PointerAttachPolicy.isGun(pid: try XCTUnwrap(GunModel.seizedPIDs.first)))
        XCTAssertTrue(PointerAttachPolicy.isGun(pid: try XCTUnwrap(GunModel.virtualGunMousePIDs.first)))
        XCTAssertFalse(PointerAttachPolicy.isGun(pid: try XCTUnwrap(GunModel.virtualGunStickPIDs.first)))
        XCTAssertFalse(PointerAttachPolicy.isGun(pid: 0x7FFF_0001))
    }
}
