import XCTest
@testable import OmniEmu

final class GunSlotTests: XCTestCase {
    func testClassifiedPlayerWinsOverName() {
        XCTAssertEqual(GunSlot.slot(player: 2, name: "OmniEmu Gun 1 Mouse"), 2)
    }

    func testFallsBackToFirstDigitInName() {
        XCTAssertEqual(GunSlot.slot(player: nil, name: "OmniEmu Gun 2 Mouse"), 2)
        XCTAssertEqual(GunSlot.slot(player: nil, name: "Gun 1 rev 3"), 1)
    }

    func testNoPlayerAndNoDigitIsNil() {
        XCTAssertNil(GunSlot.slot(player: nil, name: "Reaper"))
    }

    func testCursorOverload() {
        let classified = CursorState(id: 7, name: "OmniEmu Gun 1 Mouse", player: 2)
        let unclassified = CursorState(id: 8, name: "OmniEmu Gun 2 Mouse")
        XCTAssertEqual(GunSlot.slot(for: classified), 2)
        XCTAssertEqual(GunSlot.slot(for: unclassified), 2)
    }
}
