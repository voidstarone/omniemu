import XCTest
@testable import mamer

@MainActor
final class LightGunSetupTests: XCTestCase {
    private func status(
        gunConnected: Bool = false,
        userEnabled: Bool = false,
        driver: GunDriverState = .activated,
        watchdog: GunWatchdogStatus? = .alreadyEnabled,
        inputMonitoring: InputMonitoringAccess = .granted
    ) -> LightGunSetupStatus {
        LightGunSetupStatus(
            gunConnected: gunConnected,
            userEnabled: userEnabled,
            driver: driver,
            watchdog: watchdog,
            inputMonitoring: inputMonitoring
        )
    }

    // MARK: - LightGunSetupStatus

    func testWithoutAGunSetupIsSkippableAndListsNothing() {
        let status = status()
        XCTAssertTrue(status.canSkip)
        XCTAssertTrue(status.canFinish)
        XCTAssertFalse(status.enabled)
        XCTAssertEqual(status.items, [])
    }

    func testAConnectedGunMakesSetupMandatory() {
        let status = status(gunConnected: true, driver: .needsApproval)
        XCTAssertTrue(status.enabled, "a plugged-in gun turns light guns on")
        XCTAssertFalse(status.canSkip)
        XCTAssertFalse(status.canFinish, "the driver still needs approval")
    }

    func testAConnectedGunCanFinishOnceEveryStepIsDone() {
        XCTAssertTrue(status(gunConnected: true).canFinish)
        XCTAssertTrue(status(gunConnected: true, driver: .needsRestart).canFinish, "a pending restart is not the user's to fix in setup")
    }

    func testAFailedStepDoesNotTrapTheUser() {
        XCTAssertTrue(status(gunConnected: true, driver: .failed("boom")).canFinish)
    }

    func testEachUnfinishedStepBlocksFinishWithAGun() {
        XCTAssertFalse(status(gunConnected: true, inputMonitoring: .denied).canFinish)
        XCTAssertFalse(status(gunConnected: true, inputMonitoring: .notDetermined).canFinish)
        XCTAssertFalse(status(gunConnected: true, driver: .activating).canFinish)
        XCTAssertFalse(status(gunConnected: true, watchdog: .requiresApproval).canFinish)
        XCTAssertFalse(status(gunConnected: true, watchdog: nil).canFinish)
    }

    func testOptingInWithoutAGunNeverBlocksFinish() {
        XCTAssertTrue(status(userEnabled: true, driver: .needsApproval).canFinish)
    }

    func testItemsPointAtTheRightSettings() {
        let items = status(
            gunConnected: true,
            driver: .needsApproval,
            watchdog: .requiresApproval,
            inputMonitoring: .denied
        ).items
        XCTAssertEqual(items.map(\.kind), [.inputMonitoring, .driver, .watchdog])
        XCTAssertEqual(items.map(\.action), [
            .openSettings(.inputMonitoring),
            .openSettings(.loginItemsAndExtensions),
            .openSettings(.loginItemsAndExtensions),
        ])
        XCTAssertEqual(status(gunConnected: true, inputMonitoring: .notDetermined).items.first?.action, .requestInputMonitoring)
    }

    // MARK: - LightGunSetupController

    func testNothingInstallsWhileLightGunsAreOff() {
        let harness = LightGunSetupHarness()
        harness.controller.refresh()
        XCTAssertEqual(harness.driver.startCount, 0)
        XCTAssertEqual(harness.watchdog.registerCount, 0)
        XCTAssertEqual(harness.inputMonitoring.requestCount, 0)
    }

    func testAConnectedGunInstallsEverythingOnce() {
        let harness = LightGunSetupHarness()
        harness.detector.connected = true

        harness.controller.refresh()
        harness.controller.refresh()

        XCTAssertEqual(harness.driver.startCount, 1)
        XCTAssertEqual(harness.watchdog.registerCount, 1)
        XCTAssertEqual(harness.inputMonitoring.requestCount, 1)
        XCTAssertTrue(harness.controller.status.canFinish)
    }

    func testOptingInInstallsWithoutAGun() {
        let harness = LightGunSetupHarness()
        harness.controller.setUserEnabled(true)
        XCTAssertEqual(harness.driver.startCount, 1)
        XCTAssertEqual(harness.controller.status.watchdog, .registered)
    }

    func testApprovalsInSystemSettingsAreSeenOnRefresh() {
        let harness = LightGunSetupHarness()
        harness.detector.connected = true
        harness.driver.stateAfterStart = .needsApproval
        harness.watchdog.registerResult = .requiresApproval
        harness.inputMonitoring.answer = .denied
        harness.controller.refresh()
        XCTAssertFalse(harness.controller.status.canFinish)

        harness.driver.state = .activated
        harness.watchdog.current = .alreadyEnabled
        harness.inputMonitoring.access = .granted
        harness.controller.refresh()

        XCTAssertTrue(harness.controller.status.canFinish)
    }

    func testActionsOpenSettingsOrPrompt() {
        let harness = LightGunSetupHarness()
        harness.controller.perform(.openSettings(.loginItemsAndExtensions))
        harness.controller.perform(.requestInputMonitoring)
        XCTAssertEqual(harness.settings.opened, [.loginItemsAndExtensions])
        XCTAssertEqual(harness.inputMonitoring.requestCount, 1)
    }

    func testStatusChangesAreReported() {
        let harness = LightGunSetupHarness()
        var reported: [LightGunSetupStatus] = []
        harness.controller.onChange = { reported.append($0) }
        harness.detector.connected = true
        harness.controller.refresh()
        XCTAssertEqual(reported.last?.gunConnected, true)
    }
}
