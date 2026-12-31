import os
import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class LogitechForceCommandsTests: XCTestCase {
    func testNothingIsSentUntilThereIsAForce() {
        var wheel = LogitechForceCommands()
        XCTAssertEqual(wheel.commands(for: .none), [], "a wheel nobody pulls at keeps its own ways")
    }

    func testAPushGoesToItsSideAndEnds() {
        var wheel = LogitechForceCommands()
        XCTAssertEqual(wheel.commands(for: WheelForces(push: 1)), [[0x11, 0x08, 0x01, 0x80, 0, 0, 0]], "right")
        XCTAssertEqual(wheel.commands(for: WheelForces(push: 1)), [], "it lasts")
        XCTAssertEqual(wheel.commands(for: WheelForces(push: -1)), [[0x11, 0x08, 0xFF, 0x80, 0, 0, 0]], "left")
        XCTAssertEqual(wheel.commands(for: WheelForces(push: -1, jolt: 1)), [[0x13, 0, 0, 0, 0, 0, 0]], "they cancel out")
    }

    /// The numbers Linux's driver comes to for 0xFFFF and 0x8000.
    func testTheWheelCentresAndSlowsDownByItself() {
        var wheel = LogitechForceCommands()
        XCTAssertEqual(wheel.commands(for: WheelForces(centring: 1, damping: 1)), [
            [0x21, 0x0C, 0x0F, 0, 0x0F, 0, 0xFF], [0xFE, 0x0D, 0x07, 0x07, 0xFF, 0, 0], [0x14, 0, 0, 0, 0, 0, 0],
        ])
        XCTAssertEqual(wheel.commands(for: WheelForces(centring: 0.50001, damping: 1)), [
            [0xFE, 0x0D, 0x04, 0x04, 0x60, 0, 0], [0x14, 0, 0, 0, 0, 0, 0],
        ])
        XCTAssertEqual(wheel.commands(for: .none), [[0x23, 0, 0, 0, 0, 0, 0], [0xF5, 0, 0, 0, 0, 0, 0]])
    }

    func testAMotorNeverGetsMoreThanItCanDo() {
        XCTAssertEqual(WheelForces(centring: 5, damping: -1, push: -.infinity, jolt: .nan), WheelForces(centring: 1))
        XCTAssertEqual(WheelForces(centring: 1, push: -1).scaled(by: 0.25), WheelForces(centring: 0.25, push: -0.25))
    }

    func testAShakeDoesNotTurnARealWheel() {
        var wheel = LogitechForceCommands()
        XCTAssertEqual(wheel.commands(for: WheelForces(shake: 1)), [])
        XCTAssertEqual(WheelForces(shake: 1).shaking, 1)
        XCTAssertEqual(WheelForces(jolt: -0.5, shake: 0.25).shaking, 0.5)
    }

    func testEveryoneFeelsWhatIsTheirsAsStronglyAsTheyWant() {
        var mixer = ForceMixer(forceFeedback: .off, vibration: .strong)
        XCTAssertEqual(mixer.forces(wheel: nil, shakes: [1, 0, 0.5]), [WheelForces(shake: 1), .none, WheelForces(shake: 0.5)])
        XCTAssertEqual(mixer.forces(wheel: nil, shakes: []), [])
        let wheel = WheelForces(centring: 1, jolt: -1)
        XCTAssertEqual(mixer.forces(wheel: wheel, shakes: [1, 1]), [.none, WheelForces(shake: 1)], "the wheel is off, also as a shake")
        mixer.forceFeedback = .medium
        mixer.vibration = .gentle
        XCTAssertEqual(mixer.forces(wheel: wheel, shakes: [1, 1]), [WheelForces(centring: 0.5, jolt: -0.5), WheelForces(shake: 0.25)])
        mixer.vibration = .off
        XCTAssertEqual(mixer.forces(wheel: nil, shakes: [1]), [])
        XCTAssertEqual(mixer.forces(wheel: wheel, shakes: []), [WheelForces(centring: 0.5, jolt: -0.5)])
    }

    func testOnlySomeLogitechWheelsTakeThem() {
        func takes(_ vendor: Int, _ product: Int, release: Int = 0) -> Bool? {
            WheelModel(vendorID: vendor, productID: product, release: release, name: "Racing Wheel", steers: true)?.takesLogitechForces
        }
        XCTAssertEqual(takes(0x046D, 0xC24F), true)
        XCTAssertEqual(takes(0x046D, 0xC294), true)
        XCTAssertEqual(takes(0x046D, 0xC294, release: 0x2100), false, "the Formula Force EX")
        XCTAssertEqual(takes(0x046D, 0xC262), false, "the G920 speaks another language")
        XCTAssertEqual(takes(0x044F, 0xC24F), false)
    }
}

final class ExpiringForcesTests: XCTestCase {
    private final class Motor: ForceOutput {
        let applied = OSAllocatedUnfairLock<[WheelForces]>(initialState: [])
        let rested: XCTestExpectation?
        init(rested: XCTestExpectation? = nil) { self.rested = rested }

        func apply(_ forces: WheelForces) {
            applied.withLock { $0.append(forces) }
            if forces == .none { rested?.fulfill() }
        }
    }

    func testForcesEndWhenTheGameNoLongerRenewsThem() {
        let motor = Motor(rested: expectation(description: "rests"))
        let forces = ExpiringForces(output: motor, lifetime: .milliseconds(50))
        forces.feel(WheelForces(push: 1))
        wait(for: [motor.rested!], timeout: 5)
        XCTAssertEqual(motor.applied.withLock { $0 }, [WheelForces(push: 1), .none])
    }

    func testStoppingReturnsWithTheMotorAtRest() {
        let motor = Motor()
        let forces = ExpiringForces(output: motor, lifetime: .seconds(60))
        forces.feel(WheelForces(push: 1))
        forces.stop()
        XCTAssertEqual(motor.applied.withLock { $0.last } ?? .none, .none)
        forces.stop()
        XCTAssertLessThanOrEqual(motor.applied.withLock { $0.count }, 2, "at rest already")
    }
}
