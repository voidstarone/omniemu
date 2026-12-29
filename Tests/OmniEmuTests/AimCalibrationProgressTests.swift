import XCTest
@testable import OmniEmu

final class AimCalibrationProgressTests: XCTestCase {
    private let gunOne = CursorState(id: 11, name: "OmniEmu Gun 1 Mouse", player: 1)
    private let gunTwo = CursorState(id: 22, name: "OmniEmu Gun 2 Mouse", player: 2)
    private let bystander = CursorState(id: 33, name: "USB Mouse")

    /// Gun B is the cursor that fired the second pass, not just any cursor
    /// that is not gun A.
    func testEachPassRemembersTheGunThatFiredIt() {
        var progress = AimCalibrationProgress()

        progress.recordShot(by: gunOne, pass: 0)
        progress.recordShot(by: gunTwo, pass: 1)

        XCTAssertEqual(progress.gunA?.id, gunOne.id)
        XCTAssertEqual(progress.gunB?.id, gunTwo.id)
    }

    func testFirstShotOfAPassNamesItsGun() {
        var progress = AimCalibrationProgress()

        progress.recordShot(by: gunOne, pass: 0)
        progress.recordShot(by: bystander, pass: 0)
        progress.recordShot(by: gunTwo, pass: 1)
        progress.recordShot(by: bystander, pass: 1)

        XCTAssertEqual(progress.gunA?.id, gunOne.id)
        XCTAssertEqual(progress.gunB?.id, gunTwo.id)
    }

    func testNoSecondGunUntilTheSecondPassFires() {
        var progress = AimCalibrationProgress()

        progress.recordShot(by: gunOne, pass: 0)

        XCTAssertNil(progress.gunB)
    }

    func testRedoingTheSecondPassKeepsGunA() {
        var progress = AimCalibrationProgress()
        progress.recordShot(by: gunOne, pass: 0)
        progress.recordShot(by: gunTwo, pass: 1)

        progress.restart(fromPass: 1)

        XCTAssertEqual(progress.gunA?.id, gunOne.id)
        XCTAssertNil(progress.gunB)
    }

    func testRedoingTheFirstPassForgetsBothGuns() {
        var progress = AimCalibrationProgress()
        progress.recordShot(by: gunOne, pass: 0)
        progress.recordShot(by: gunTwo, pass: 1)

        progress.restart(fromPass: 0)

        XCTAssertNil(progress.gunA)
        XCTAssertNil(progress.gunB)
    }

    /// Esc while the "SAVED" banner is up must not cancel a run whose
    /// result is already on its way to onFinish.
    func testCancelIsRefusedOnceTheResultIsShown() {
        var progress = AimCalibrationProgress()
        XCTAssertTrue(progress.canCancel)

        progress.markFinished()

        XCTAssertFalse(progress.canCancel)
        XCTAssertTrue(progress.finished)
    }
}
