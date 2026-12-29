import AppKit
import XCTest
@testable import OmniEmu

/// The unit tests are hosted in OmniEmu.app; the app must not boot for them.
final class TestHostTests: XCTestCase {
    func testXCTestConfigurationInTheEnvironmentMeansHostingTests() {
        XCTAssertTrue(TestHost.isHostingTests(
            environment: ["XCTestConfigurationFilePath": "/tmp/session.xctestconfiguration"],
            classLookup: { _ in nil }
        ))
    }

    func testLoadedXCTestClassMeansHostingTests() {
        XCTAssertTrue(TestHost.isHostingTests(
            environment: [:],
            classLookup: { $0 == "XCTestCase" ? XCTestCase.self : nil }
        ))
    }

    func testOrdinaryLaunchIsNotATestHost() {
        XCTAssertFalse(TestHost.isHostingTests(environment: ["HOME": "/Users/someone"], classLookup: { _ in nil }))
    }

    /// The real AppDelegate loads the user's config, talks to the guns and
    /// rewrites emulator settings; a test run must never install it.
    @MainActor
    func testTheHostRunsTestsWithTheInertDelegate() {
        XCTAssertTrue(NSApplication.shared.delegate is TestHostAppDelegate)
    }
}
