import XCTest
import SindenHelperLib

final class SindenOverlayLayoutTests: XCTestCase {
    func testStripsFrameScreenEdges() {
        let layout = SindenOverlayLayout(size: CGSize(width: 1920, height: 1080), thickness: 20)
        let strips = layout.strips

        XCTAssertEqual(strips.count, 4)
        // Top and bottom span the full width.
        XCTAssertTrue(strips.contains(CGRect(x: 0, y: 1060, width: 1920, height: 20)), "top strip")
        XCTAssertTrue(strips.contains(CGRect(x: 0, y: 0, width: 1920, height: 20)), "bottom strip")
        // Left and right span the full height.
        XCTAssertTrue(strips.contains(CGRect(x: 0, y: 0, width: 20, height: 1080)), "left strip")
        XCTAssertTrue(strips.contains(CGRect(x: 1900, y: 0, width: 20, height: 1080)), "right strip")
    }

    func testThicknessIsFractionOfScreenHeight() {
        let thickness = SindenOverlayLayout.thickness(screenSize: CGSize(width: 1920, height: 1080), fraction: 0.02)
        XCTAssertEqual(thickness, 21.6, accuracy: 0.001)
    }

    func testZeroThicknessYieldsEmptyStrips() {
        let layout = SindenOverlayLayout(size: CGSize(width: 800, height: 600), thickness: 0)
        XCTAssertTrue(layout.strips.allSatisfy(\.isEmpty))
    }
}

final class SindenCommandTests: XCTestCase {
    func testShowPayloadFormatsThicknessToFourDecimals() {
        let command = SindenCommand.show(thickness: 0.035, pid: nil)
        XCTAssertEqual(command.notificationName, "omniemu.sinden.show")
        XCTAssertEqual(command.userInfo["thickness"], "0.0350")
        XCTAssertNil(command.userInfo["pid"], "no pid when not fitting a window")
    }

    func testShowPayloadCarriesPID() {
        let command = SindenCommand.show(thickness: 0.02, pid: 4242)
        XCTAssertEqual(command.userInfo["pid"], "4242")
    }

    func testHideAndQuitPayloads() {
        XCTAssertEqual(SindenCommand.hide.notificationName, "omniemu.sinden.hide")
        XCTAssertEqual(SindenCommand.quit.notificationName, "omniemu.sinden.quit")
        XCTAssertTrue(SindenCommand.hide.userInfo.isEmpty)
        XCTAssertTrue(SindenCommand.quit.userInfo.isEmpty)
    }
}

private struct SilentPoster: SindenCommandPosting {
    func post(_ command: SindenCommand) {}
}

final class SindenHelperServiceTests: XCTestCase {
    private final class CapturingDisplay: SindenOverlayDisplaying {
        var shown: [Double] = []
        var hideCount = 0
        func show(thickness: Double, contentFrame: CGRect?) { shown.append(thickness) }
        func hide() { hideCount += 1 }
    }

    private final class CapturingObserver: SindenCommandObserving {
        var handler: (@Sendable (SindenCommand) -> Void)?
        func start(handler: @escaping @Sendable (SindenCommand) -> Void) {
            self.handler = handler
        }
        func send(_ command: SindenCommand) {
            handler?(command)
        }
    }

    /// The service hops commands to the main actor via a Task; pump the main
    /// queue so tests observe the routed command synchronously.
    private func drainMainQueue() {
        let expectation = XCTestExpectation(description: "main queue drained")
        DispatchQueue.main.async { expectation.fulfill() }
        wait(for: [expectation], timeout: 1)
    }

    @MainActor
    private func makeService(
        display: CapturingDisplay,
        observer: CapturingObserver,
        parentPID: @escaping () -> Int32 = { 42 }
    ) -> (service: SindenHelperService, exitRecorder: ExitRecorder) {
        let exitRecorder = ExitRecorder()
        let service = SindenHelperService(
            display: display,
            observer: observer,
            poster: SilentPoster(),
            currentParentPID: parentPID,
            exitProcess: { code in
                exitRecorder.codes.append(code)
            },
            makeWindowFitter: { _, _ in nil }
        )
        return (service, exitRecorder)
    }

    private final class ExitRecorder {
        var codes: [Int32] = []
    }

    @MainActor
    func testShowRoutesThicknessToDisplay() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let service = makeService(display: display, observer: observer).service
        service.start()

        observer.send(.show(thickness: 0.03, pid: nil))
        drainMainQueue()

        XCTAssertEqual(display.shown, [0.03])
    }

    @MainActor
    func testHideRoutesToDisplay() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let service = makeService(display: display, observer: observer).service
        service.start()

        observer.send(.show(thickness: 0.02, pid: nil))
        observer.send(.hide)
        drainMainQueue()

        XCTAssertEqual(display.hideCount, 1)
    }

    @MainActor
    func testQuitHidesAndExits() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let made = makeService(display: display, observer: observer)
        made.service.start()

        XCTAssertEqual(made.exitRecorder.codes.count, 0)
        observer.send(.show(thickness: 0.02, pid: nil))
        observer.send(.quit)
        drainMainQueue()

        XCTAssertEqual(made.exitRecorder.codes, [0])
        XCTAssertEqual(display.hideCount, 1)
    }

    @MainActor
    func testIgnoresCommandsUntilStarted() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let service = makeService(display: display, observer: observer).service

        observer.send(.show(thickness: 0.02, pid: nil))
        drainMainQueue()

        XCTAssertTrue(display.shown.isEmpty, "commands before start() must not reach the display")
    }

    private final class RecordingFitter: SindenWindowFitting {
        var startedCount = 0
        var stoppedCount = 0
        var onWindowFitted: ((CGRect) -> Void)?
        func start() { startedCount += 1 }
        func stop() { stoppedCount += 1 }
    }

    @MainActor
    func testShowWithPIDStartsWindowFitterAndHideStopsIt() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let fitter = RecordingFitter()
        let service = SindenHelperService(
            display: display,
            observer: observer,
            poster: SilentPoster(),
            currentParentPID: { 42 },
            exitProcess: { _ in },
            makeWindowFitter: { _, _ in fitter }
        )
        service.start()

        observer.send(.show(thickness: 0.02, pid: 99))
        drainMainQueue()
        XCTAssertEqual(fitter.startedCount, 1)

        observer.send(.hide)
        drainMainQueue()
        XCTAssertEqual(fitter.stoppedCount, 1)
    }

    @MainActor
    func testShowWithoutPIDLeavesFitterStopped() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let fitter = RecordingFitter()
        let service = SindenHelperService(
            display: display,
            observer: observer,
            poster: SilentPoster(),
            currentParentPID: { 42 },
            exitProcess: { _ in },
            makeWindowFitter: { _, _ in fitter }
        )
        service.start()

        observer.send(.show(thickness: 0.02, pid: nil))
        drainMainQueue()

        XCTAssertEqual(fitter.startedCount, 0, "border-only preview must not touch any window")
    }

    @MainActor
    func testToggleDismissedHidesAndRestores() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let fitter = RecordingFitter()
        let service = SindenHelperService(
            display: display,
            observer: observer,
            poster: SilentPoster(),
            currentParentPID: { 42 },
            exitProcess: { _ in },
            makeWindowFitter: { _, _ in fitter }
        )
        service.start()
        observer.send(.show(thickness: 0.02, pid: 99))
        drainMainQueue()
        XCTAssertEqual(fitter.startedCount, 1)
        XCTAssertEqual(display.hideCount, 0)

        service.toggleDismissed()
        XCTAssertEqual(display.hideCount, 1)
        XCTAssertEqual(fitter.stoppedCount, 1, "dismiss stops the fitter so controls are usable")

        service.toggleDismissed()
        drainMainQueue()
        XCTAssertEqual(fitter.startedCount, 2, "restore refits the game window")
    }

    @MainActor
    func testNewShowCommandClearsDismissedState() {
        let display = CapturingDisplay()
        let observer = CapturingObserver()
        let service = makeService(display: display, observer: observer).service
        service.start()

        observer.send(.show(thickness: 0.02, pid: nil))
        drainMainQueue()
        service.toggleDismissed()
        XCTAssertEqual(display.hideCount, 1)

        observer.send(.show(thickness: 0.02, pid: nil))
        drainMainQueue()
        XCTAssertEqual(display.shown.count, 2, "a new show must always re-display the border")
    }
}

final class SindenWindowFitTests: XCTestCase {
    func testTargetFrameInsetsDisplayByThicknessFraction() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let target = SindenWindowFit.targetFrame(displayBounds: display, thicknessFraction: 0.02)

        XCTAssertEqual(target.minX, 21.6, accuracy: 0.01)
        XCTAssertEqual(target.minY, 21.6, accuracy: 0.01)
        XCTAssertEqual(target.width, 1876.8, accuracy: 0.01)
        XCTAssertEqual(target.height, 1036.8, accuracy: 0.01)
    }

    func testTargetFrameOnSecondaryDisplayUsesDisplayOrigin() {
        let display = CGRect(x: 1920, y: 100, width: 1600, height: 900)
        let target = SindenWindowFit.targetFrame(displayBounds: display, thicknessFraction: 0.02)

        XCTAssertEqual(target.minX, 1920 + 18, accuracy: 0.01)
        XCTAssertEqual(target.minY, 100 + 18, accuracy: 0.01)
    }
}
