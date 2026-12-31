import GunIdentity
import HIDAccess
import IOKit.hid
import os
import PlayerControl
import XCTest
@testable import LibretroPlayerLib

@MainActor
final class GunInputTests: XCTestCase {
    private func stick(_ slot: Int) throws -> FakeHIDDevice {
        FakeHIDDevice(HIDDeviceInfo(vendorID: VirtualGunIdentity.vendorID, productID: try XCTUnwrap(VirtualGunIdentity.stickProductID(slot: slot))))
    }

    /// Points right by `share`.
    private func report(_ share: Double, buttons: UInt8 = 0) -> [UInt8] {
        let x = Int(share * Double(VirtualGunIdentity.axisMaximum))
        return [1, UInt8(x & 0xFF), UInt8(x >> 8), 0, 0, 0, 0, 0, 0, buttons, 0]
    }

    func testGunsKeepTheirOrderAndLayouts() throws {
        let first = try stick(1), second = try stick(2), access = FakeHIDAccess([second, first])
        let guns = GunInput(access: access, layouts: [:], log: { XCTFail($0) })
        first.report(report(0))
        second.report(report(1, buttons: 1))
        XCTAssertEqual(guns.states().map(\.x), [-1, 1])
        XCTAssertEqual(guns.states().map(\.trigger), [false, true])

        access.unplug(first)
        XCTAssertFalse(first.isOpen)
        XCTAssertEqual(guns.states().map(\.x), [1])
        let back = try stick(1)
        access.plugIn(back)
        XCTAssertEqual(guns.states().map(\.x), [0, 1], "nothing heard of it yet")
        second.report([2, 0, 0])
        XCTAssertEqual(guns.states().map(\.x), [0, 1], "another kind of report")
    }

    func testTroubleIsLogged() throws {
        let gun = try stick(1), access = FakeHIDAccess([gun])
        gun.refusesAll = true
        var lines: [String] = []
        let guns = GunInput(access: access, layouts: [:], log: { lines.append($0) })
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(guns.states().isEmpty)
    }
}

@MainActor
final class WheelInputTests: XCTestCase {
    private func wheel(at place: Int, product: Int = 0xC24F, name: String? = "G29") -> FakeHIDDevice {
        FakeHIDDevice(HIDDeviceInfo(name: name, vendorID: 0x046D, productID: product, locationID: place), elements: [
            HIDElementDescription(usagePage: UInt32(kHIDPage_GenericDesktop), usage: UInt32(kHIDUsage_GD_X), cookie: 1, logicalMax: 65535),
            HIDElementDescription(usagePage: UInt32(kHIDPage_GenericDesktop), usage: UInt32(kHIDUsage_GD_Z), cookie: 2, logicalMax: 255),
            HIDElementDescription(usagePage: UInt32(kHIDPage_Button), usage: 1, cookie: 3, logicalMax: 1),
        ])
    }

    private func steering(_ input: WheelInput, _ pad: PlayerDevices.Gamepad) -> Float? {
        input.input(of: pad.id, layout: nil, sticksAreDpad: false)?.analog.left.x
    }

    func testWheelsAreNumberedByWhereTheyArePluggedIn() throws {
        let left = wheel(at: 1), right = wheel(at: 2, name: nil), stick = wheel(at: 3, product: 0xC215, name: "Extreme 3D Pro")
        left.current = [1: 65535]
        let access = FakeHIDAccess([right, stick, left]), input = WheelInput(access: access, log: { XCTFail($0) })
        XCTAssertTrue(input.refresh())
        XCTAssertFalse(input.refresh(), "nothing new")
        XCTAssertFalse(stick.isOpen)
        let both = input.connected
        XCTAssertEqual(both.map(\.id.number), [1, 2])
        XCTAssertEqual(both.first?.name, "G29")
        XCTAssertNotEqual(both.last?.name, "")
        XCTAssertEqual(steering(input, both[0]), 1, "turned before the game started")
        right.report(kHIDPage_GenericDesktop, kHIDUsage_GD_X, 0)
        XCTAssertEqual(steering(input, both[1]), -1)
        XCTAssertEqual(steering(input, both[0]), 1)

        access.unplug(left)
        XCTAssertTrue(input.refresh())
        XCTAssertFalse(left.isOpen)
        XCTAssertEqual(input.connected.map(\.id.number), [2], "keeps its number")
        access.plugIn(wheel(at: 5))
        XCTAssertTrue(input.refresh())
        XCTAssertEqual(input.connected.map(\.id.number), [2, 1], "gets the free one")
    }

    func testForcesReachTheirWheelAndEndWithIt() async throws {
        let wheels = [wheel(at: 1), wheel(at: 2)], access = FakeHIDAccess(wheels)
        let input = WheelInput(access: access, log: { XCTFail($0) })
        XCTAssertTrue(input.refresh())
        input.feel(WheelForces(push: 1), on: input.connected[1].id)
        // The motor has a queue of its own.
        for _ in 0 ..< 200 where wheels[1].told.reports.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let push = try XCTUnwrap(wheels[1].told.reports.first)
        XCTAssertFalse(wheels[0].told.reports.contains(push))
        input.stopForces()
        XCTAssertGreaterThanOrEqual(wheels[1].told.reports.count, 2, "its end")
        access.unplug(wheels[1])
        XCTAssertTrue(input.refresh())
        XCTAssertEqual(wheels[1].closings, 1)
    }

    func testAWheelThatCannotBeReadIsNoWheel() {
        let wheel = wheel(at: 1), lines = OSAllocatedUnfairLock(initialState: 0)
        wheel.refusesAll = true
        let input = WheelInput(access: FakeHIDAccess([wheel]), log: { _ in lines.withLock { $0 += 1 } })
        XCTAssertFalse(input.refresh())
        XCTAssertTrue(input.connected.isEmpty)
        XCTAssertEqual(lines.withLock { $0 }, 1)
    }
}
