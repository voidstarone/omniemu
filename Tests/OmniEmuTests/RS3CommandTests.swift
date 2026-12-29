import XCTest
@testable import OmniEmu

final class RS3CommandTests: XCTestCase {
    func testEveryCommandEncodesTwoASCIIBytes() {
        let commands: [RS3Command] = [
            .enterExternalControl, .exitExternalControl,
            .recoil(bullets: 1), .recoil(bullets: 5), .slideBack, .slideReturn,
            .rumble, .screen16x9, .screen4x3,
        ]
        for command in commands {
            XCTAssertEqual(command.bytes.count, 2, "\(command) must be exactly two bytes")
        }
    }

    func testExactByteValues() {
        XCTAssertEqual(RS3Command.enterExternalControl.bytes, Array("ZS".utf8))
        XCTAssertEqual(RS3Command.exitExternalControl.bytes, Array("ZX".utf8))
        XCTAssertEqual(RS3Command.recoil(bullets: 3).bytes, Array("Z3".utf8))
        XCTAssertEqual(RS3Command.slideBack.bytes, Array("Z0".utf8))
        XCTAssertEqual(RS3Command.slideReturn.bytes, Array("Z6".utf8))
        XCTAssertEqual(RS3Command.rumble.bytes, Array("ZZ".utf8))
        XCTAssertEqual(RS3Command.screen16x9.bytes, Array("ZW".utf8))
        XCTAssertEqual(RS3Command.screen4x3.bytes, Array("ZN".utf8))
    }

    func testRecoilBulletCountClamped() {
        XCTAssertEqual(RS3Command.recoil(bullets: 0).bytes, Array("Z1".utf8))
        XCTAssertEqual(RS3Command.recoil(bullets: 7).bytes, Array("Z5".utf8))
    }
}
