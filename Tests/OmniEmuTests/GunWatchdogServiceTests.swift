import os.log
import ServiceManagement
import XCTest
@testable import OmniEmu

final class GunWatchdogServiceTests: XCTestCase {
    private struct LaunchdError: Error {}

    private final class FakeDaemon: LaunchDaemonRegistration {
        var status: SMAppService.Status = .notRegistered
        var registerError: Error?
        var unregisterError: Error?
        private(set) var registerCalls = 0
        private(set) var unregisterCalls = 0

        func register() throws {
            registerCalls += 1
            if let registerError { throw registerError }
        }

        func unregister() throws {
            unregisterCalls += 1
            if let unregisterError { throw unregisterError }
        }
    }

    private final class LogRecorder {
        private(set) var entries: [(OSLogType, String)] = []
        func record(_ type: OSLogType, _ message: String) { entries.append((type, message)) }
        var errorCount: Int { entries.filter { $0.0 == .error }.count }
    }

    private func makeService(_ daemon: FakeDaemon, _ log: LogRecorder) -> GunWatchdogServiceImpl {
        GunWatchdogServiceImpl(daemon: daemon, log: { log.record($0, $1) })
    }

    func testSuccessfulRegistrationReportsRegistered() {
        let daemon = FakeDaemon()
        let log = LogRecorder()

        XCTAssertEqual(makeService(daemon, log).registerIfNeeded(), .registered)
        XCTAssertEqual(daemon.registerCalls, 1)
        XCTAssertEqual(log.errorCount, 0)
    }

    /// Registering an already-enabled daemon throws; that is the normal
    /// relaunch case, not a failure worth an error log.
    func testThrowingRegistrationOfAnEnabledDaemonIsAlreadyEnabled() {
        let daemon = FakeDaemon()
        daemon.status = .enabled
        daemon.registerError = LaunchdError()
        let log = LogRecorder()

        XCTAssertEqual(makeService(daemon, log).registerIfNeeded(), .alreadyEnabled)
        XCTAssertEqual(log.errorCount, 0)
    }

    func testPendingApprovalIsReportedAndLogged() {
        let daemon = FakeDaemon()
        daemon.status = .requiresApproval
        daemon.registerError = LaunchdError()
        let log = LogRecorder()

        XCTAssertEqual(makeService(daemon, log).registerIfNeeded(), .requiresApproval)
        XCTAssertEqual(log.errorCount, 1)
    }

    func testRealFailureCarriesTheError() {
        let daemon = FakeDaemon()
        daemon.status = .notFound
        daemon.registerError = LaunchdError()
        let log = LogRecorder()

        guard case .failed = makeService(daemon, log).registerIfNeeded() else {
            return XCTFail("a daemon that is not enabled after a throw is a failure")
        }
        XCTAssertEqual(log.errorCount, 1)
    }

    func testUnregisterReportsTheOutcome() {
        let daemon = FakeDaemon()
        let log = LogRecorder()
        let service = makeService(daemon, log)

        XCTAssertEqual(service.unregister(), .unregistered)
        daemon.unregisterError = LaunchdError()
        guard case .failed = service.unregister() else {
            return XCTFail("a throwing unregister is a failure")
        }
        XCTAssertEqual(daemon.unregisterCalls, 2)
    }
}
