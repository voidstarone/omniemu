import XCTest
import GunCalibrationLib
@testable import OmniEmu

final class GunButtonInputDecoderTests: XCTestCase {
    private func decode(_ usagePage: UInt32, _ usage: UInt32, _ value: Int) -> GunButtonInput? {
        GunButtonInputDecoder.decodePress(usagePage: usagePage, usage: usage, value: value)
    }

    func testKeyAndButtonPressesDecode() {
        XCTAssertEqual(decode(0x07, 0x18, 1), .key(usage: 0x18))
        XCTAssertEqual(decode(0x09, 2, 1), .button(number: 2))
    }

    func testKeyAndButtonReleasesAreIgnored() {
        XCTAssertNil(decode(0x07, 0x18, 0))
        XCTAssertNil(decode(0x09, 2, 0))
    }

    /// Regression: a blanket `value != 0` release filter ran before the
    /// hat case, so hat north (value 0) could never be captured.
    func testHatNorthIsAPress() {
        XCTAssertEqual(decode(0x01, 0x39, 0), .hat(position: 0))
    }

    func testEveryHatDirectionDecodesAndNeutralDoesNot() {
        for position in 0...7 {
            XCTAssertEqual(decode(0x01, 0x39, position), .hat(position: UInt32(position)))
        }
        XCTAssertNil(decode(0x01, 0x39, 8))
        XCTAssertNil(decode(0x01, 0x39, 15))
        XCTAssertNil(decode(0x01, 0x39, -1))
    }

    func testPhantomElementAndAimAxesAreIgnored() {
        XCTAssertNil(decode(0x07, GunButtonInputDecoder.phantomUsage, 1))
        XCTAssertNil(decode(0x01, GunButtonInputDecoder.phantomUsage, 0))
        XCTAssertNil(decode(0x01, 0x30, 512))
        XCTAssertNil(decode(0x01, 0x31, 0))
    }
}
