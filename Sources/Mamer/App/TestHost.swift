import AppKit

/// Detects that this process is hosting the unit-test bundle. Tests are
/// injected into Mamer.app, so without this every test run would boot the
/// whole app against the user's real config and hardware.
enum TestHost {
    static func isHostingTests(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        classLookup: (String) -> AnyClass? = { NSClassFromString($0) }
    ) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil || classLookup("XCTestCase") != nil
    }
}

/// Delegate used while hosting tests: does nothing, so the run loop starts
/// and the tests execute without launching any part of the app.
@MainActor
final class TestHostAppDelegate: NSObject, NSApplicationDelegate {}
