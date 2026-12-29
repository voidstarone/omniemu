import XCTest
@testable import OmniEmu

final class CursorPinPolicyTests: XCTestCase {
    private let pin = CGPoint(x: 1904, y: 540)

    func testCursorAtPinPointIsLeftAlone() {
        XCTAssertFalse(CursorPinPolicy.shouldWarp(current: pin, pin: pin))
        // Window-server rounding of the warped position is not a move.
        XCTAssertFalse(CursorPinPolicy.shouldWarp(current: CGPoint(x: 1904.5, y: 539.5), pin: pin))
    }

    /// Regression: the decision used to compare the (constant) pin point
    /// with the last pin point, so after the first warp it answered "no"
    /// forever. It must answer from the live cursor location every time.
    func testCursorDraggedAwayIsWarpedEveryTime() {
        let dragged = CGPoint(x: 400, y: 300)
        XCTAssertTrue(CursorPinPolicy.shouldWarp(current: dragged, pin: pin))
        // Asking again with the same pin point still warps: no memory.
        XCTAssertTrue(CursorPinPolicy.shouldWarp(current: dragged, pin: pin))
        XCTAssertTrue(CursorPinPolicy.shouldWarp(current: CGPoint(x: 1904, y: 100), pin: pin))
        XCTAssertTrue(CursorPinPolicy.shouldWarp(current: CGPoint(x: 1800, y: 540), pin: pin))
    }

    /// Just inside the primary screen's right edge, vertically centred.
    func testPinPointSitsInsideRightEdge() {
        let frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(CursorPinPolicy.pinPoint(primaryScreenFrame: frame), CGPoint(x: 1904, y: 540))
    }

    func testUnreadableCursorLocationWarps() {
        XCTAssertTrue(CursorPinPolicy.shouldWarp(current: nil, pin: pin))
    }
}
