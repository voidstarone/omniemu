import AppKit
import GunCalibrationLib
import XCTest
@testable import OmniEmu

@MainActor
final class GunCalibrationClientTests: XCTestCase {
    private final class RecordingPoster: GunCalibrationCommandPosting, @unchecked Sendable {
        private let lock = NSLock()
        private var commands: [GunCalibrationCommand] = []

        var posted: [GunCalibrationCommand] {
            lock.lock()
            defer { lock.unlock() }
            return commands
        }

        func post(_ command: GunCalibrationCommand) {
            lock.lock()
            defer { lock.unlock() }
            commands.append(command)
        }
    }

    @MainActor
    private final class FakeHelperProcess: GunCalibrationHelperProcess {
        var isRunning = true
        var runningApplication: NSRunningApplication? { nil }
    }

    @MainActor
    private final class FakeLauncher: GunCalibrationHelperLaunching {
        /// nil simulates a helper that could not be started.
        var process: FakeHelperProcess?
        private(set) var launchedScreens: [Int] = []
        private(set) var onExit: (@MainActor @Sendable () -> Void)?

        func launch(screenIndex: Int, onExit: @escaping @MainActor @Sendable () -> Void) -> GunCalibrationHelperProcess? {
            launchedScreens.append(screenIndex)
            guard let process else { return nil }
            self.onExit = onExit
            return process
        }

        func simulateExit() {
            process?.isRunning = false
            onExit?()
        }
    }

    private struct NoClosings: GunCalibrationClosedObserving {
        func start(handler: @escaping @Sendable (Bool) -> Void) {}
    }

    /// Without a helper nothing ever reports "closed", so an Esc monitor
    /// installed anyway would swallow the key for the rest of the session.
    func testEscapeIsNotCapturedWhenTheHelperFailsToStart() {
        let launcher = FakeLauncher()
        let client = GunCalibrationClient(poster: RecordingPoster(), launcher: launcher, closings: NoClosings(), app: FakeApp())

        client.start(screenIndex: 1)

        XCTAssertEqual(launcher.launchedScreens, [1])
        XCTAssertFalse(client.isForwardingEscape)
    }

    func testEscapeIsForwardedWhileTheHelperRuns() {
        let launcher = FakeLauncher()
        launcher.process = FakeHelperProcess()
        let client = GunCalibrationClient(poster: RecordingPoster(), launcher: launcher, closings: NoClosings(), app: FakeApp())

        client.start(screenIndex: 0)

        XCTAssertTrue(client.isForwardingEscape)
        client.shutdown()
    }

    func testHelperExitStopsForwardingEscape() {
        let launcher = FakeLauncher()
        launcher.process = FakeHelperProcess()
        let client = GunCalibrationClient(poster: RecordingPoster(), launcher: launcher, closings: NoClosings(), app: FakeApp())
        client.start(screenIndex: 0)

        launcher.simulateExit()

        XCTAssertFalse(client.isForwardingEscape)
    }

    func testShutdownStopsForwardingEscapeAndAsksTheHelperToQuit() {
        let launcher = FakeLauncher()
        launcher.process = FakeHelperProcess()
        let poster = RecordingPoster()
        let client = GunCalibrationClient(poster: poster, launcher: launcher, closings: NoClosings(), app: FakeApp())
        client.start(screenIndex: 0)

        client.shutdown()

        XCTAssertFalse(client.isForwardingEscape)
        XCTAssertEqual(poster.posted, [.quit])
    }

    func testRunningHelperIsReusedInsteadOfRelaunched() {
        let launcher = FakeLauncher()
        launcher.process = FakeHelperProcess()
        let poster = RecordingPoster()
        let client = GunCalibrationClient(poster: poster, launcher: launcher, closings: NoClosings(), app: FakeApp())

        client.start(screenIndex: 0)
        client.start(screenIndex: 2)

        XCTAssertEqual(launcher.launchedScreens, [0])
        XCTAssertEqual(poster.posted, [.start(screenIndex: 2)])
        client.shutdown()
    }
}
