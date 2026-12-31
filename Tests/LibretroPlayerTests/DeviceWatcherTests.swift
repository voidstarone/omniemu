import HIDAccess
import IOKit.hid
@testable import LibretroPlayerLib
import PlayerControl
import XCTest

@MainActor
final class DeviceWatcherTests: XCTestCase {
    private final class Monitor: HIDDeviceMonitoring {
        var devices: [HIDDeviceInfo] = []
        var onChange: (() -> Void)?
        private(set) var isRunning = false
        func start() { isRunning = true }
        func stop() { isRunning = false }
    }

    func testOnlyRealChangesAreReported() {
        let monitor = Monitor()
        let desk = HIDDeviceInfo(name: "Desk", vendorID: 1, productID: 1, primaryUsage: kHIDUsage_GD_Keyboard)
        let mouse = HIDDeviceInfo(name: "G Pro", vendorID: 2, productID: 2, primaryUsage: kHIDUsage_GD_Mouse)
        monitor.devices = [desk]
        let watcher = DeviceWatcherImpl(monitor: monitor) { vendorID, _ in vendorID == 9 }
        var changes = 0
        watcher.onChange = { changes += 1 }
        XCTAssertTrue(monitor.isRunning)
        XCTAssertEqual(watcher.keyboard, .external("Desk"))
        XCTAssertEqual(watcher.connected.map(\.name), [.external("Desk")])

        monitor.onChange?()
        XCTAssertEqual(changes, 0, "nothing new")
        monitor.devices.append(HIDDeviceInfo(name: "Gun", vendorID: 9, productID: 9, primaryUsage: kHIDUsage_GD_Mouse))
        monitor.onChange?()
        XCTAssertEqual(changes, 0, "guns are not mice")
        monitor.devices.append(mouse)
        monitor.onChange?()
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(watcher.mice.map(\.name), ["G Pro"])
        monitor.devices = []
        monitor.onChange?()
        XCTAssertEqual(changes, 2)
        XCTAssertNil(watcher.keyboard)
    }
}
