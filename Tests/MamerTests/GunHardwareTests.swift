import XCTest
@testable import mamer
import GunCalibrationLib

final class GunHardwareTests: XCTestCase {
    // MARK: - GunModel classification

    func testClassifyRS3ReaperPIDs() {
        // 0x5740/0x5741 from the manual, plus the cabinet's guns
        // (0x5750/0x5751), which send the Reaper key set.
        XCTAssertEqual(GunModel.classify(pid: 0x5740), .rs3Reaper)
        XCTAssertEqual(GunModel.classify(pid: 0x5741), .rs3Reaper)
        XCTAssertEqual(GunModel.classify(pid: 0x5750), .rs3Reaper)
        XCTAssertEqual(GunModel.classify(pid: 0x5751), .rs3Reaper)
    }

    func testClassifyVirtualDevicePIDs() {
        XCTAssertEqual(GunModel.classify(pid: 0x6001), .virtualGunMouse)
        XCTAssertEqual(GunModel.classify(pid: 0x6002), .virtualGunMouse)
        XCTAssertEqual(GunModel.classify(pid: 0x6011), .virtualGunStick)
        XCTAssertEqual(GunModel.classify(pid: 0x6012), .virtualGunStick)
    }

    func testClassifyUnknownPID() {
        XCTAssertEqual(GunModel.classify(pid: 0x1234), .unknown)
        XCTAssertEqual(GunModel.classify(pid: 0), .unknown)
    }

    func testSeizedPIDsCoverPhysicalGunsOnly() {
        XCTAssertTrue(GunModel.seizedPIDs.isSuperset(of: GunModel.retroShooterPIDs))
        XCTAssertTrue(GunModel.seizedPIDs.isSuperset(of: GunModel.rs3ReaperPIDs))
        XCTAssertTrue(GunModel.seizedPIDs.isDisjoint(with: GunModel.virtualGunMousePIDs))
        XCTAssertTrue(GunModel.seizedPIDs.isDisjoint(with: GunModel.virtualGunStickPIDs))
    }

    func testVirtualSlotMapping() {
        XCTAssertEqual(GunModel.virtualSlot(pid: 0x6001), 1)
        XCTAssertEqual(GunModel.virtualSlot(pid: 0x6002), 2)
        XCTAssertEqual(GunModel.virtualSlot(pid: 0x6011), 1)
        XCTAssertEqual(GunModel.virtualSlot(pid: 0x6012), 2)
        XCTAssertNil(GunModel.virtualSlot(pid: 0x5740))
        XCTAssertNil(GunModel.virtualSlot(pid: 0x5750))
    }

    func testVirtualGunStickPIDIsTheInverseOfVirtualSlot() {
        XCTAssertEqual(GunModel.virtualGunStickPID(slot: 1), 0x6011)
        XCTAssertEqual(GunModel.virtualGunStickPID(slot: 2), 0x6012)
        XCTAssertNil(GunModel.virtualGunStickPID(slot: 0))
        XCTAssertNil(GunModel.virtualGunStickPID(slot: 3))
    }

    // MARK: - Reaper key maps

    func testReaperKeyMapsArePerPlayer() {
        XCTAssertEqual(ReaperKeyMap.map(forPlayer: 1), .player1)
        XCTAssertEqual(ReaperKeyMap.map(forPlayer: 2), .player2)
        XCTAssertNil(ReaperKeyMap.map(forPlayer: 3))
        XCTAssertNil(ReaperKeyMap.map(forPlayer: 0))
    }

    /// Player-switch classification relies on distinctive key sets: the
    /// two layouts overlap on "Y" (1P d-pad down, 2P stick press) and on
    /// "6" (aux/hold on both, verified 2026-11-25), so shared keys must
    /// be excluded from classification.
    func testReaperSharedAndDistinctiveKeys() {
        XCTAssertEqual(ReaperKeyMap.sharedKeys, ["6", "Y"])
        XCTAssertTrue(ReaperKeyMap.distinctiveSetsAreDisjoint)
        XCTAssertTrue(ReaperKeyMap.player1.distinctiveKeys.contains("KEYCODE_LEFT"))
        XCTAssertTrue(ReaperKeyMap.player1.distinctiveKeys.contains("KEYCODE_RIGHT"))
        XCTAssertFalse(ReaperKeyMap.player2.distinctiveKeys.contains("Y"))
    }

    /// The usage-based player rule: distinctive keys name the DIP player
    /// directly, shared keys carry no information.
    func testPlayerClassificationByUsage() {
        XCTAssertEqual(ReaperKeyMap.player(forUsage: 0x18), 2) // U = 2P d-pad up
        XCTAssertEqual(ReaperKeyMap.player(forUsage: 0x1B), 2) // X = 2P d-pad right
        XCTAssertEqual(ReaperKeyMap.player(forUsage: 0x1F), 2) // 2 = 2P reload
        XCTAssertEqual(ReaperKeyMap.player(forUsage: 0x17), 1) // T = 1P d-pad up
        XCTAssertEqual(ReaperKeyMap.player(forUsage: 0x4F), 1) // right arrow = 1P
        XCTAssertNil(ReaperKeyMap.player(forUsage: 0x1C))      // Y = shared
        XCTAssertNil(ReaperKeyMap.player(forUsage: 0x23))      // 6 = shared
        XCTAssertNil(ReaperKeyMap.player(forUsage: 0x29))      // Esc = no layout key
        XCTAssertEqual(ReaperKeyMap.keyName(forUsage: 0x50), "KEYCODE_LEFT")
        XCTAssertEqual(ReaperKeyMap.keyName(forUsage: 0x52), "KEYCODE_UP")
        XCTAssertEqual(ReaperKeyMap.keyName(forUsage: 0x1A), "W")
        XCTAssertNil(ReaperKeyMap.keyName(forUsage: 0x29))
    }

    func testReaperKeyMapsContainAllControls() {
        // Five keys per stick cluster: four directions plus press.
        let p1 = ReaperKeyMap.player1
        XCTAssertEqual(Set([p1.dpad.up, p1.dpad.down, p1.dpad.left, p1.dpad.right, p1.dpad.press]).count, 5)
        XCTAssertEqual(Set([p1.stick.up, p1.stick.down, p1.stick.left, p1.stick.right, p1.stick.press]).count, 5)
        let p2 = ReaperKeyMap.player2
        XCTAssertEqual(Set([p2.dpad.up, p2.dpad.down, p2.dpad.left, p2.dpad.right, p2.dpad.press]).count, 5)
        XCTAssertEqual(Set([p2.stick.up, p2.stick.down, p2.stick.left, p2.stick.right, p2.stick.press]).count, 5)
    }

    func testReaperReloadKeysMatchManual() {
        XCTAssertEqual(ReaperKeyMap.player1.reloadKey, "1")
        XCTAssertEqual(ReaperKeyMap.player2.reloadKey, "2")
    }

    func testReaperArrowKeysNormalizeToUsages() {
        let keys = ReaperKeyMap.player1.allKeys
        XCTAssertTrue(keys.contains("KEYCODE_LEFT"))
        XCTAssertTrue(keys.contains("KEYCODE_RIGHT"))
        XCTAssertFalse(keys.contains("←"))
        XCTAssertFalse(keys.contains("→"))
    }

    // MARK: - Reaper profile

    func testReaperProfileControlsComplete() {
        let ids = Set(RS3ReaperProfile.controls.map(\.id))
        XCTAssertEqual(ids, ["slide", "dpad", "trigger", "sideButton", "reloadButton", "auxHoldButton", "magazineButton", "stick", "dipSwitch", "leds"])
        // The schematic anchors must name exactly the profiled controls.
        let anchorIDs = Set(ReaperLayoutView.anchors.map(\.controlID))
        XCTAssertEqual(anchorIDs, ids)
    }

    func testReaperTriggerSuggestsButtonOne() {
        let trigger = RS3ReaperProfile.controls.first { $0.id == "trigger" }
        XCTAssertEqual(trigger?.kind, .trigger)
        XCTAssertEqual(trigger?.mamePorts, ["P1_BUTTON1", "P2_BUTTON1"])
        XCTAssertTrue(trigger?.defaultInputs.contains("Mouse left button") == true)
    }

    func testReaperInterfacesMatchManual() {
        XCTAssertEqual(RS3ReaperProfile.interfaces, ["Mouse", "Keyboard", "Joystick"])
        XCTAssertEqual(RS3ReaperProfile.productIDs, [0x5740, 0x5741, 0x5750, 0x5751])
    }
}
