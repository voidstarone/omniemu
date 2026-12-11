import XCTest
import GunCalibrationLib
@testable import mamer

/// The device-to-player rules behind the Controllers tab's Detect button.
final class GunDeviceSelectionTests: XCTestCase {
    private func device(_ kind: MAMEInputListParser.DeviceKind, _ index: Int, _ name: String = "x") -> MAMEInputListParser.Device {
        MAMEInputListParser.Device(kind: kind, index: index, name: name)
    }

    func testFirstTwoLightgunsBecomeTheGuns() {
        let selection = GunDeviceSelection.resolve(devices: [
            device(.lightgun, 4), device(.lightgun, 2), device(.lightgun, 7),
        ])
        XCTAssertEqual(selection.gunPlayer1, 2)
        XCTAssertEqual(selection.gunPlayer2, 4)
        XCTAssertTrue(selection.statusText.contains("3 lightguns (guns set to 2 and 4)"))
    }

    func testLastTwoMiceUsedWithoutLightguns() {
        let selection = GunDeviceSelection.resolve(devices: [
            device(.mouse, 1), device(.mouse, 2), device(.mouse, 3),
        ])
        XCTAssertEqual(selection.gunPlayer1, 2)
        XCTAssertEqual(selection.gunPlayer2, 3)
        XCTAssertTrue(selection.statusText.contains("3 mice (guns set to 2 and 3)"))
    }

    func testSingleGunDeviceLeavesPopupsAndWarns() {
        let selection = GunDeviceSelection.resolve(devices: [device(.lightgun, 1)])
        XCTAssertNil(selection.gunPlayer1)
        XCTAssertNil(selection.gunPlayer2)
        XCTAssertTrue(selection.statusText.contains("gun devices missing"))
    }

    func testGunSticksMatchBySlotName() {
        let selection = GunDeviceSelection.resolve(devices: [
            device(.joystick, 3, "Mamer Gun 2 Stick"),
            device(.joystick, 5, "Mamer Gun 1 Stick"),
            device(.joystick, 1, "Fight Stick"),
        ])
        XCTAssertEqual(selection.stickPlayer1, 5)
        XCTAssertEqual(selection.stickPlayer2, 3)
        XCTAssertTrue(selection.statusText.contains("gun sticks set to 5 and 3"))
    }

    func testUnmatchedJoysticksAreNeverGuessed() {
        let selection = GunDeviceSelection.resolve(devices: [device(.joystick, 1, "Fight Stick")])
        XCTAssertNil(selection.stickPlayer1)
        XCTAssertNil(selection.stickPlayer2)
        XCTAssertTrue(selection.statusText.contains("no gun sticks matched by name"))
    }

    func testNoDevicesSaysNothingWasSeen() {
        let selection = GunDeviceSelection.resolve(devices: [])
        XCTAssertEqual(selection.statusText, "MAME saw no guns or mice — plug the controllers in and try again.")
    }

    func testGunStickSlotParsing() {
        XCTAssertEqual(GunDeviceSelection.gunStickSlot(named: "Mamer Gun 1 Stick"), 1)
        XCTAssertEqual(GunDeviceSelection.gunStickSlot(named: "Gun 2 Stick (x)"), 2)
        XCTAssertNil(GunDeviceSelection.gunStickSlot(named: "Gun 3 Stick"))
        XCTAssertNil(GunDeviceSelection.gunStickSlot(named: "Gamepad"))
    }

    func testStatusCopyForSeizedReaperWithPlayer() {
        let gun = DetectedGun(
            model: .rs3Reaper, productID: 0x5750, name: "Reaper",
            player: 2, virtualSlot: nil, seizedByDext: true
        )
        let lines = GunDeviceStatusCopy.lines(for: gun)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines.last, "Gun switch reads player 2.")
    }

    func testStatusCopyForVirtualMouseNamesTheSlot() {
        let gun = DetectedGun(
            model: .virtualGunMouse, productID: 0, name: "v",
            player: nil, virtualSlot: 1, seizedByDext: false
        )
        XCTAssertEqual(GunDeviceStatusCopy.lines(for: gun).count, 1)
        XCTAssertTrue(GunDeviceStatusCopy.lines(for: gun)[0].contains("GUNCODE_1"))
    }
}
