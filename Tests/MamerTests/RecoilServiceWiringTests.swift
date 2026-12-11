import XCTest
@testable import mamer

final class RecoilServiceWiringTests: XCTestCase {
    /// A service rebuilt after a Preferences save used to come up without
    /// the session callback, so the idle gun display kept the serial ports
    /// while a game armed the guns.
    func testAttachWiresBothTheStatusAndTheSessionCallback() {
        // Never started: no network, no ports.
        let service = RecoilService(
            config: RecoilConfig(enabled: false),
            registry: LightGunDriverRegistry(),
            loadPluginSpecs: { [] },
            loadINI: { _ in nil }
        )
        var statuses: [String] = []
        var sessions: [Bool] = []

        RecoilServiceWiring.attach(
            to: service,
            onStatus: { statuses.append($0) },
            onSessionChanged: { sessions.append($0) }
        )
        service.onStatus?("Recoil: waiting")
        service.onSessionChanged?(true)

        XCTAssertEqual(statuses, ["Recoil: waiting"])
        XCTAssertEqual(sessions, [true], "the session callback must be attached on every construction path")
    }
}
