import XCTest
@testable import mamer

final class GunSDLIdentityTests: XCTestCase {
    /// Stick GUIDs were probed from DuckStation's SDL3 on the cabinet.
    func testStickGuidsMatchProbedDevices() {
        XCTAssertEqual(GunSDLIdentity.stickGuid(slot: 1), "0300c535830400001160000000020000")
        XCTAssertEqual(GunSDLIdentity.stickGuid(slot: 2), "0300f635830400001260000000020000")
    }

    /// Pad GUIDs follow the same SDL_CreateJoystickGUID layout with the
    /// Xbox 360 VID/PID (045E/028E) and the "Mamer GamePad-N" name CRC.
    /// Not yet probed on hardware: re-pin from SDL if the cabinet disagrees.
    func testPadGuidsUseXbox360IdentityAndGamePadNames() {
        XCTAssertEqual(GunSDLIdentity.padProductName(slot: 1), "GamePad-9")
        XCTAssertEqual(GunSDLIdentity.padProductName(slot: 2), "GamePad-10")
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("Mamer GamePad-9"), 0xAF75)
        XCTAssertEqual(GunSDLIdentity.padGuid(slot: 1), "030075af5e0400008e02000000020000")
        XCTAssertEqual(GunSDLIdentity.padGuid(slot: 2), "030069335e0400008e02000000020000")
    }

    /// SDL turns "GamePad-N" into player index N-1; PCSX2 binds SDL-<index>.
    func testPadPlayerIndexes() {
        XCTAssertEqual(GunSDLIdentity.padPlayerIndex(slot: 1), 8)
        XCTAssertEqual(GunSDLIdentity.padPlayerIndex(slot: 2), 9)
    }
}
