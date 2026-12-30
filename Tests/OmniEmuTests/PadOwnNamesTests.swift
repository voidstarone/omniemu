import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
final class PadOwnNamesTests: XCTestCase {
    private struct Pads: HIDPadListing {
        let pads: [ConnectedPad]
        func attached() -> [ConnectedPad] { pads }
    }

    private struct Names: BluetoothNameReading, PadOwnNaming {
        let known: [String: String]
        func names() -> [String: String] { known }
        func ownNames() -> [String: String] { known }
    }

    private final class Connection: PlayerConnecting {
        var report: (@MainActor (PlayerReport) -> Void)?
        func send(_ message: HostMessage) {}
        func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void) { report = onReport }
    }

    func testTheSystemsReportIsReadByAddress() {
        let report = """
        {"SPBluetoothDataType": [{"controller_properties": {"controller_state": "attrib_on"},
          "device_connected": [{"Blue Controller": {"device_address": "AA:BB:01", "device_minorType": "Gamepad"}}],
          "device_not_connected": [{"Headphones": {"device_address": "AA:BB:09"}}, {"No Address": {}}]}]}
        """
        XCTAssertEqual(
            BluetoothNamesImpl(runner: ScriptedProcessRunner.printing(report)).names(),
            ["aabb01": "Blue Controller", "aabb09": "Headphones"]
        )
        XCTAssertEqual(BluetoothNamesImpl(runner: ScriptedProcessRunner.printing("nonsense")).names(), [:])
        XCTAssertEqual(BluetoothNamesImpl(runner: ScriptedProcessRunner.failingToLaunch()).names(), [:])
    }

    func testOnlyAPadWithoutATwinIsNamed() {
        var twin = TestPads.dualSense
        twin.serial = "aa-bb-07"
        let names = Names(known: ["aabb01": "Blue Controller", "aabb07": "Red Controller"])
        func found(_ pads: ConnectedPad...) -> [String: String] {
            PadOwnNamesImpl(pads: Pads(pads: pads), bluetooth: names).ownNames()
        }
        XCTAssertEqual(found(TestPads.dualSense, TestPads.dualShock4), [TestPads.dualSense.name: "Blue Controller"])
        XCTAssertEqual(found(TestPads.dualSense, twin), [:], "nobody knows which is which")
        XCTAssertEqual(found(), [:])
    }

    func testAGamesPadsAreNamedAndStayNamed() async {
        let model = "DualSense Wireless Controller"
        let inner = Connection()
        let connection = PadNamingConnectionImpl(inner, naming: Names(known: [model: "Blue Controller"]))
        var heard: [String] = []
        let named = expectation(description: "named")
        connection.listen { report in
            guard case .devices(let devices) = report else { return }
            heard += devices.gamepads.map(\.name)
            if heard.count == 2 { named.fulfill() }
        }
        let devices = PlayerDevices(gamepads: [.init(id: GamepadID(kind: "dualSense", number: 1), name: model)])
        inner.report?(.devices(devices))
        await fulfillment(of: [named], timeout: 5)
        inner.report?(.devices(devices))
        XCTAssertEqual(heard, [model, "Blue Controller", "Blue Controller"], "the wait for the name is only once")
    }
}
