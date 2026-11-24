import XCTest
@testable import GunCalibrationLib

final class CalibrationSessionTests: XCTestCase {
    func testSequenceMatchesManualOrder() {
        XCTAssertEqual(CalibrationSession.sequence, [
            .center, .upperLeft, .lowerRight, .upperRight,
        ])
    }

    func testPositionsAreNormalizedInsideTheScreen() {
        for target in CalibrationSession.sequence {
            let position = CalibrationSession.position(of: target)
            XCTAssertGreaterThanOrEqual(position.x, 0)
            XCTAssertLessThanOrEqual(position.x, 1)
            XCTAssertGreaterThanOrEqual(position.y, 0)
            XCTAssertLessThanOrEqual(position.y, 1)
        }
        // Corner targets sit inset from the edges, not on them.
        let upperLeft = CalibrationSession.position(of: .upperLeft)
        XCTAssertGreaterThan(upperLeft.x, 0)
        XCTAssertGreaterThan(upperLeft.y, 0)
    }

    func testRecordShotAdvancesThroughAllTargets() {
        var session = CalibrationSession()
        XCTAssertFalse(session.isComplete)
        XCTAssertEqual(session.currentTarget, .center)

        XCTAssertFalse(session.recordShot())
        XCTAssertEqual(session.currentTarget, .upperLeft)
        XCTAssertEqual(session.shotsRecorded, 1)

        XCTAssertFalse(session.recordShot())
        XCTAssertEqual(session.currentTarget, .lowerRight)

        XCTAssertFalse(session.recordShot())
        XCTAssertEqual(session.currentTarget, .upperRight)

        XCTAssertTrue(session.recordShot())
        XCTAssertTrue(session.isComplete)
        XCTAssertNil(session.currentTarget)
        XCTAssertEqual(session.shotsRecorded, 4)
    }

    func testExtraShotsAfterCompletionAreIgnored() {
        var session = CalibrationSession(currentIndex: CalibrationSession.sequence.count)
        XCTAssertTrue(session.isComplete)
        XCTAssertFalse(session.recordShot())
        XCTAssertEqual(session.shotsRecorded, CalibrationSession.sequence.count)
    }
}
