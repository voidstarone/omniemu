import Clocks
import CoreGraphics
import GunIdentity
import HIDAccess
import IOKit.hid
import XCTest
@testable import OmniEmu

private let desktop = kHIDPage_GenericDesktop, button = kHIDPage_Button
private let x = kHIDUsage_GD_X, y = kHIDUsage_GD_Y

@MainActor
private func elements(_ usages: [(page: Int, usage: Int, range: ClosedRange<Int>)]) -> [HIDElementDescription] {
    usages.enumerated().map { index, element in
        HIDElementDescription(
            usagePage: UInt32(element.page), usage: UInt32(element.usage), cookie: UInt32(index + 1),
            logicalMin: element.range.lowerBound, logicalMax: element.range.upperBound
        )
    }
}

@MainActor
final class CursorDeviceTrackerTests: XCTestCase {
    /// Remembers whom it was told to ask.
    private final class Poller: AxisPolling {
        private(set) var polled: Set<UInt64> = []
        private(set) var send: (@MainActor (AxisSamples) -> Void)?
        /// Called when a device may no longer be asked.
        var onUnregister: ((UInt64) -> Void)?

        func start(onSamples: @escaping @MainActor (AxisSamples) -> Void) { send = onSamples }
        func stop() {
            send = nil
            polled = []
        }
        func register(id: UInt64, x: HIDElementReading?, y: HIDElementReading?) { polled.insert(id) }
        func unregister(id: UInt64) {
            polled.remove(id)
            onUnregister?(id)
        }
    }

    private final class Pinner: CursorPinning {
        private(set) var pins = 0
        func pinIfNeeded() { pins += 1 }
    }

    private let poller = Poller(), pinner = Pinner(), access = FakeHIDAccess(), permission = FakeInputMonitoring()
    private var time = 0.0

    private func tracker(ignoresRealGuns: Bool = false, pins: Bool = true) -> CursorDeviceTracker {
        CursorDeviceTracker(
            access: access, permission: permission, axisPoller: poller, cursorPinner: pinner, pinSystemCursor: pins,
            ignoreRealGunPIDs: ignoresRealGuns, classifier: nil, clock: StubUptimeClock { [unowned self] in time }
        )
    }

    private func gun(_ product: Int, at place: Int, usage: Int = kHIDUsage_GD_Mouse, range: ClosedRange<Int> = 0 ... 1000) -> FakeHIDDevice {
        FakeHIDDevice(
            HIDDeviceInfo(name: "Gun", vendorID: PhysicalGunIdentity.vendorID, productID: product, locationID: place, primaryUsage: usage),
            elements: elements([(desktop, x, range), (desktop, y, range), (button, 1, 0 ... 1), (button, 2, 0 ... 1)])
        )
    }

    func testTwoGunsOfOneModelHaveACursorEach() {
        let guns = [gun(0x5750, at: 1), gun(0x5750, at: 2)], tracker = tracker()
        guns.forEach(access.plugIn)
        tracker.start()
        guns[0].report(desktop, x, 250)
        guns[1].report(desktop, x, 750)
        guns[1].report(button, 1, 1, at: 12)
        XCTAssertEqual(tracker.cursors.map(\.x), [0.25, 0.75])
        XCTAssertEqual(tracker.cursors.map(\.triggerArmed), [false, true])
        XCTAssertEqual(tracker.cursors.map(\.triggerTime), [nil, 12])
        XCTAssertEqual(guns.map(\.isExclusive), [false, false])
        XCTAssertGreaterThan(pinner.pins, 0)
    }

    func testAxesThatAreNotReportedArePolled() {
        let gun = gun(0x6001, at: 7), tracker = tracker(pins: false)
        access.plugIn(gun)
        tracker.start()
        XCTAssertEqual(poller.polled, [7])
        poller.send?([7: (x: 100, y: 900)])
        XCTAssertEqual(tracker.cursors.first?.x, 0.1)
        XCTAssertEqual(tracker.cursors.first?.y, 0.9)
        XCTAssertEqual(pinner.pins, 0)

        gun.report(desktop, x, 100)
        XCTAssertEqual(poller.polled, [], "it does report them")
    }

    func testAGunIsNoLongerPolledWhenItIsClosed() {
        let gun = gun(0x6001, at: 7), tracker = tracker()
        var detached: [Int32] = [], wasOpen = false
        tracker.onGunDetached = { detached.append($0.pid) }
        poller.onUnregister = { _ in wasOpen = gun.isOpen }
        access.plugIn(gun)
        tracker.start()
        access.unplug(gun)
        XCTAssertTrue(wasOpen)
        XCTAssertFalse(gun.isOpen)
        XCTAssertEqual(detached, [0x6001])
        XCTAssertTrue(tracker.cursors.isEmpty)
    }

    func testTheDriversGunsStandInForTheRealOnes() {
        let real = gun(0x5750, at: 1), mouse = gun(0x6001, at: 2), stick = gun(0x6011, at: 3, usage: kHIDUsage_GD_Joystick)
        [real, mouse, stick].forEach(access.plugIn)
        let tracker = tracker(ignoresRealGuns: true)
        tracker.start()
        XCTAssertEqual([real, mouse, stick].map(\.isOpen), [false, true, false])

        tracker.setIgnoresRealGuns(false)
        XCTAssertEqual([real, mouse, stick].map(\.isOpen), [true, true, false])
        tracker.stop()
        XCTAssertEqual([real, mouse, stick].map(\.isOpen), [false, false, false])
        XCTAssertFalse(access.isRunning)
    }

    func testOnlyOnePointerPerDeviceAndNoneForMiceOrPads() {
        let first = gun(0x5750, at: 1), second = gun(0x5750, at: 1), mouse = gun(1, at: 2, range: -127 ... 127)
        let pad = gun(2, at: 3, usage: kHIDUsage_GD_GamePad), nowhere = [gun(3, at: 0), gun(4, at: 0)]
        ([first, second, mouse, pad] + nowhere).forEach(access.plugIn)
        let tracker = tracker()
        tracker.start()
        XCTAssertEqual([first, second, mouse, pad].map(\.isOpen), [true, false, false, false])
        XCTAssertEqual(nowhere.map(\.isOpen), [true, true], "without a place they may be two")
        XCTAssertEqual(tracker.cursors.count, 3)
    }
}

@MainActor
final class HIDGamepadSourceTests: XCTestCase {
    private func pad(_ product: Int = 2, vendor: Int = 1, usage: Int = kHIDUsage_GD_GamePad, absolute: Bool = false) -> FakeHIDDevice {
        FakeHIDDevice(
            HIDDeviceInfo(vendorID: vendor, productID: product, primaryUsage: usage),
            elements: elements([(desktop, kHIDUsage_GD_Hatswitch, 0 ... 7), (button, 1, 0 ... 1), (button, 2, 0 ... 1)]
                + (absolute ? [(desktop, x, 0 ... 1023)] : []))
        )
    }

    func testPadsOfOneModelSteerTogether() {
        let pads = [pad(), pad()], source = HIDGamepadSource(access: FakeHIDAccess(pads))
        source.start()
        pads[0].report(desktop, kHIDUsage_GD_Hatswitch, 2)
        pads[1].report(desktop, kHIDUsage_GD_Hatswitch, 0)
        XCTAssertEqual(source.dpad.x, 1)
        XCTAssertEqual(source.dpad.y, 1)
        pads[1].report(button, 2, 1)
        XCTAssertEqual(source.pollButtonPresses(), [2])
        XCTAssertEqual(source.pollButtonPresses(), [])
        source.stop()
        XCTAssertEqual(source.dpad.x, 0)
        XCTAssertEqual(pads.map(\.isOpen), [false, false])
    }

    func testAPadThatGoesLetsGoOfTheDpad() {
        let pad = pad(), access = FakeHIDAccess([pad]), source = HIDGamepadSource(access: access)
        source.start()
        pad.report(desktop, kHIDUsage_GD_Hatswitch, 6)
        XCTAssertEqual(source.dpad.x, -1)
        access.unplug(pad)
        XCTAssertEqual(source.dpad.x, 0)
        XCTAssertFalse(pad.isOpen)
    }

    func testPadsAreTakenExclusivelyWherePossible() {
        let plain = pad(), taken = pad(), gun = pad(usage: kHIDUsage_GD_Mouse, absolute: true)
        taken.refusesExclusive = true
        let source = HIDGamepadSource(access: FakeHIDAccess([plain, taken, gun]))
        source.start()
        XCTAssertEqual([plain, taken, gun].map(\.isOpen), [true, true, true])
        XCTAssertEqual([plain, taken, gun].map(\.isExclusive), [true, false, false], "the cursor needs the gun as well")
        gun.report(button, 1, 1)
        XCTAssertEqual(source.pollButtonPresses(), [], "the trigger is the cursor's")
    }

    func testOthersKeepTheirPads() {
        let sony = pad(vendor: 0x054C), stick = pad(0x6011, vendor: VirtualGunIdentity.vendorID)
        HIDGamepadSource(access: FakeHIDAccess([sony, stick])).start()
        XCTAssertFalse(sony.isOpen)
        XCTAssertFalse(stick.isOpen, "emulators read the driver's sticks")
    }
}

@MainActor
final class GunPressMonitorTests: XCTestCase {
    private func device(_ product: Int?) throws -> FakeHIDDevice {
        FakeHIDDevice(
            HIDDeviceInfo(vendorID: VirtualGunIdentity.vendorID, productID: try XCTUnwrap(product)),
            elements: elements([(button, 1, 0 ... 1), (button, 2, 0 ... 1)])
        )
    }

    func testButtonsAreToldByGunWhileTheMiceAreSilent() throws {
        let sticks = try VirtualGunIdentity.slots.map { try device(VirtualGunIdentity.stickProductID(slot: $0)) }
        let mouse = try device(VirtualGunIdentity.mouseProductID(slot: 1)), real = try device(0x5750)
        let access = FakeHIDAccess(sticks + [mouse, real]), monitor = GunPressMonitorImpl(access: access)
        var held: [[Int: Set<PadControl>]] = []
        monitor.onChange = { held.append($0) }
        monitor.start()
        XCTAssertEqual(monitor.connectedSlots, [1, 2])
        XCTAssertTrue(mouse.isExclusive)
        XCTAssertFalse(real.isOpen)

        let first = try XCTUnwrap(GunPadButton.allCases.first { $0.rawButton == 0 }).control
        sticks[1].report(button, 1, 1)
        sticks[1].report(button, 1, 1)
        XCTAssertEqual(held, [[2: [first]]], "told once")
        access.unplug(sticks[1])
        XCTAssertEqual(held.last, [:])
        XCTAssertEqual(monitor.connectedSlots, [1])
        monitor.stop()
        XCTAssertEqual((sticks + [mouse]).map(\.isOpen), [false, false, false])
    }
}

@MainActor
final class HIDHomeButtonMonitorTests: XCTestCase {
    func testEveryPressIsToldOnce() {
        let sony = FakeHIDDevice(HIDDeviceInfo(vendorID: 0x054C, productID: 0x0CE6))
        let xbox = FakeHIDDevice(
            HIDDeviceInfo(vendorID: 0x045E, productID: 0x0B13), elements: elements([(button, 13, 0 ... 1), (button, 1, 0 ... 1)])
        )
        let gun = FakeHIDDevice(HIDDeviceInfo(vendorID: VirtualGunIdentity.padVendorID, productID: VirtualGunIdentity.padProductID))
        let monitor = HIDHomeButtonMonitorImpl(access: FakeHIDAccess([sony, xbox, gun]))
        var presses = 0
        monitor.onPressed = { presses += 1 }
        monitor.start()
        XCTAssertFalse(gun.isOpen, "not a real pad")

        var report = [UInt8](repeating: 0, count: 78)
        report[0] = 0x31
        sony.report(report)
        XCTAssertEqual(presses, 0)
        report[11] = 1
        sony.report(report)
        sony.report(report)
        XCTAssertEqual(presses, 1)
        xbox.report(button, 1, 1)
        XCTAssertEqual(presses, 1)
        xbox.report(button, 13, 1)
        xbox.report(button, 13, 0)
        XCTAssertEqual(presses, 2)
        monitor.stop()
        XCTAssertEqual([sony, xbox].map(\.isOpen), [false, false])
    }
}

@MainActor
final class DeviceSessionsTests: XCTestCase {
    private let keyboard = FakeHIDDevice(
        HIDDeviceInfo(name: "Keyboard", vendorID: 1, productID: 2), elements: elements([(kHIDPage_KeyboardOrKeypad, 0x04, 0 ... 1)])
    )

    func testKeyboardsAreReadOnlyWithPermission() {
        let permission = FakeInputMonitoring(), access = FakeHIDAccess([keyboard])
        let reader = KeyboardReaderImpl(access: access, permission: permission)
        var held: [Set<Int>] = []
        reader.onChange = { held.append($0.values.reduce(into: []) { $0.formUnion($1) }) }
        permission.access = .denied
        XCTAssertFalse(reader.start())
        XCTAssertFalse(access.isRunning)

        permission.access = .granted
        XCTAssertTrue(reader.start())
        keyboard.report(kHIDPage_KeyboardOrKeypad, 0x04, 1)
        XCTAssertEqual(held.last, [0], "the A key")
        access.unplug(keyboard)
        XCTAssertEqual(held.last, [])
        XCTAssertFalse(keyboard.isOpen)
        reader.stop()
        XCTAssertFalse(access.isRunning)
    }
}

final class AxisPollerTests: XCTestCase {
    /// Tells whether it is being asked right now.
    private final class SlowReader: HIDElementReading, @unchecked Sendable {
        private let lock = NSLock()
        private var isBusy = false, isDone = false
        private(set) var hasBeenAskedTooLate = false

        func value() -> Int? {
            lock.withLock {
                if isDone { hasBeenAskedTooLate = true }
                isBusy = true
            }
            usleep(2000)
            lock.withLock { isBusy = false }
            return 5
        }

        /// The device is closed now.
        func finish() -> Bool { lock.withLock { isDone = true; return !isBusy } }
    }

    @MainActor
    func testADeviceIsLeftAloneOnceForgotten() async {
        let poller = AxisPollerImpl(rateHz: 500), reader = SlowReader(), heard = expectation(description: "samples")
        heard.assertForOverFulfill = false
        poller.register(id: 1, x: reader, y: nil)
        poller.start { samples in
            if samples[1]?.x == 5, samples[1]?.y == nil { heard.fulfill() }
        }
        await fulfillment(of: [heard], timeout: 5)
        poller.unregister(id: 1)
        XCTAssertTrue(reader.finish())
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(reader.hasBeenAskedTooLate)
        poller.stop()
    }
}

@MainActor
final class SystemCursorPinnerTests: XCTestCase {
    func testTheCursorIsWarpedOnlyWhenItMoved() {
        var place = CGPoint(x: 10, y: 10), warps: [CGPoint] = []
        let pinner = SystemCursorPinnerImpl(
            currentCursorLocation: { place }, primaryScreenFrame: { CGRect(x: 0, y: 0, width: 1000, height: 600) },
            warp: { warps.append($0); place = $0 }
        )
        pinner.pinIfNeeded()
        pinner.pinIfNeeded()
        XCTAssertEqual(warps, [CGPoint(x: 984, y: 300)])
        SystemCursorPinnerImpl(currentCursorLocation: { place }, primaryScreenFrame: { nil }, warp: { warps.append($0) }).pinIfNeeded()
        XCTAssertEqual(warps.count, 1, "no display")
    }
}
