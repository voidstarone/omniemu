import XCTest
@testable import OmniEmu

@MainActor
final class GamepadControllerTests: XCTestCase {
    private class FakeSource: GamepadSource {
        var dpad: (x: Int, y: Int) = (0, 0)
        var presses: Set<Int> = []
        let name: String
        let log: (String) -> Void

        init(name: String, log: @escaping (String) -> Void = { _ in }) {
            self.name = name
            self.log = log
        }

        func start() { log("\(name).start") }
        func stop() { log("\(name).stop") }
        func pollButtonPresses() -> Set<Int> {
            defer { presses.removeAll() }
            return presses
        }
    }

    private final class FakeExcludingSource: FakeSource, RealGunExcludingGamepadSource {
        var excludeRealGunPIDs = false
    }

    func testDpadSumsSourcesAndClamps() {
        let first = FakeSource(name: "a")
        let second = FakeSource(name: "b")
        let controller = GamepadController(sources: [first, second])
        first.dpad = (1, 0)
        second.dpad = (1, -1)
        XCTAssertEqual(controller.dpad.x, 1)
        XCTAssertEqual(controller.dpad.y, -1)
        second.dpad = (-1, 1)
        XCTAssertEqual(controller.dpad.x, 0)
        XCTAssertEqual(controller.dpad.y, 1)
    }

    func testPollUnitesAndConsumesEverySource() {
        let first = FakeSource(name: "a")
        let second = FakeSource(name: "b")
        first.presses = [1, 8]
        second.presses = [2]
        let controller = GamepadController(sources: [first, second])
        XCTAssertEqual(controller.pollButtonPresses(), [1, 2, 8])
        XCTAssertEqual(controller.pollButtonPresses(), [])
    }

    func testLifecycleReachesEverySourceInOrder() {
        var log: [String] = []
        let controller = GamepadController(sources: [
            FakeSource(name: "a") { log.append($0) },
            FakeSource(name: "b") { log.append($0) },
        ])
        controller.start()
        controller.stop()
        XCTAssertEqual(log, ["a.start", "b.start", "a.stop", "b.stop"])
    }

    func testRealGunExclusionReachesOnlySourcesThatSupportIt() {
        let excluding = FakeExcludingSource(name: "hid")
        let controller = GamepadController(sources: [FakeSource(name: "mfi"), excluding])
        controller.setRealGunsExcluded(true)
        XCTAssertTrue(excluding.excludeRealGunPIDs)
        controller.setRealGunsExcluded(false)
        XCTAssertFalse(excluding.excludeRealGunPIDs)
    }
}
