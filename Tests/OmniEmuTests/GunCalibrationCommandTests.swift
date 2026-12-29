import XCTest
import GunCalibrationLib

final class GunCalibrationCommandTests: XCTestCase {
    func testDismissTravelsOnItsOwnNameWithoutPayload() {
        XCTAssertEqual(GunCalibrationCommand.dismiss.notificationName, "omniemu.guncalibration.dismiss")
        XCTAssertTrue(GunCalibrationCommand.dismiss.userInfo.isEmpty)
        XCTAssertNotEqual(GunCalibrationCommand.dismiss.notificationName, GunCalibrationCommand.quit.notificationName)
    }

    @MainActor
    func testServiceHidesOverlayOnDismissWithoutExiting() {
        final class Display: CalibrationOverlayDisplaying {
            var presented: [Int?] = []
            var stopped = false
            func present(screenIndex: Int?) { presented.append(screenIndex) }
            func stop() { stopped = true }
        }
        final class Observer: GunCalibrationCommandObserving {
            var handler: (@Sendable (GunCalibrationCommand) -> Void)?
            func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void) { self.handler = handler }
        }
        let display = Display()
        let observer = Observer()
        var exited = false
        let service = CalibrationService(display: display, observer: observer, currentParentPID: { 1 }, exitProcess: { _ in exited = true })
        service.start()
        observer.handler?(.start(screenIndex: 1))
        observer.handler?(.dismiss)
        let delivered = expectation(description: "commands delivered")
        Task { @MainActor in delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        XCTAssertEqual(display.presented, [1, nil])
        XCTAssertFalse(display.stopped)
        XCTAssertFalse(exited)
    }
}
