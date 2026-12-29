import XCTest
@testable import OmniEmu

final class GunSDLIdentityTests: XCTestCase {
    /// The layout was probed from DuckStation's SDL3 on the cabinet, under
    /// the devices' old names; the checksum of the new ones is computed.
    func testStickGuidsFollowTheProbedLayout() {
        XCTAssertEqual(GunSDLIdentity.stickGuid(slot: 1), "0300fa81830400001160000000020000")
        XCTAssertEqual(GunSDLIdentity.stickGuid(slot: 2), "0300c981830400001260000000020000")
    }

    /// Pad GUIDs follow the same SDL_CreateJoystickGUID layout with the
    /// Xbox 360 VID/PID (045E/028E) and the "OmniEmu GamePad-N" name CRC.
    /// Not yet probed on hardware: re-pin from SDL if the cabinet disagrees.
    func testPadGuidsUseXbox360IdentityAndGamePadNames() {
        XCTAssertEqual(GunSDLIdentity.padProductName(slot: 1), "GamePad-9")
        XCTAssertEqual(GunSDLIdentity.padProductName(slot: 2), "GamePad-10")
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("OmniEmu GamePad-9"), 0x676C)
        XCTAssertEqual(GunSDLIdentity.padGuid(slot: 1), "03006c675e0400008e02000000020000")
        XCTAssertEqual(GunSDLIdentity.padGuid(slot: 2), "030060f95e0400008e02000000020000")
    }

    /// SDL turns "GamePad-N" into player index N-1; PCSX2 binds SDL-<index>.
    func testPadPlayerIndexes() {
        XCTAssertEqual(GunSDLIdentity.padPlayerIndex(slot: 1), 8)
        XCTAssertEqual(GunSDLIdentity.padPlayerIndex(slot: 2), 9)
    }
}
