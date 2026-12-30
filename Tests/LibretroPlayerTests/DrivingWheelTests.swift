import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class DrivingWheelTests: XCTestCase {
    private let logitech = 0x046D
    private let x = WheelElement.axis(0x30), y = WheelElement.axis(0x31), z = WheelElement.axis(0x32), rz = WheelElement.axis(0x35)

    private func model(_ vendor: Int, _ product: Int, _ name: String = "", steers: Bool = false) -> WheelModel? {
        WheelModel(vendorID: vendor, productID: product, name: name, steers: steers)
    }

    private func wheel(_ product: Int) throws -> DrivingWheel {
        DrivingWheel(model: try XCTUnwrap(model(logitech, product)))
    }

    func testOnlyWheelsAreWheels() {
        XCTAssertNotNil(model(logitech, 0xC24F), "a known one, whatever it is called")
        XCTAssertNotNil(model(1, 2, "Some Racing Wheel"))
        XCTAssertNotNil(model(1, 2, "SimuCUBE", steers: true))
        XCTAssertNil(model(logitech, 0xC215, "Extreme 3D Pro"), "a flight stick")
        XCTAssertNil(model(0x054C, 0x0CE6, "DualSense Wireless Controller"))
    }

    func testTheWheelTurnsAsFarAsTheCabinets() throws {
        var g29 = try wheel(0xC24F)
        XCTAssertEqual(g29.nextInput(steersDpad: false), PlayerInput(), "nothing reported yet")
        func steering(degrees: Double) -> Float {
            g29.take(Int(32768 + degrees / 900 * 65535), of: x, range: 0 ... 65535)
            return g29.nextInput(steersDpad: false).analog.left.x
        }
        XCTAssertEqual(steering(degrees: 0), 0, accuracy: 0.001)
        XCTAssertEqual(steering(degrees: 67.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(steering(degrees: -135), -1, accuracy: 0.001)
        XCTAssertEqual(steering(degrees: 400), 1, "no further")
    }

    func testPedalsRestAtEitherEnd() throws {
        for restsHigh in [true, false] {
            var g29 = DrivingWheel(model: try XCTUnwrap(model(1, 2, "Racing Wheel")))
            func push(_ share: Double, _ pedal: WheelElement) { g29.take(Int((restsHigh ? 1 - share : share) * 255), of: pedal, range: 0 ... 255) }
            push(0.02, z)
            push(0, rz)
            XCTAssertEqual(g29.nextInput(steersDpad: false).analog.rightTrigger, 0.02, accuracy: 0.01)
            push(1, z)
            push(0.4, rz)
            let input = g29.nextInput(steersDpad: false)
            XCTAssertEqual(input.analog.rightTrigger, 1, accuracy: 0.01)
            XCTAssertEqual(input.analog.leftTrigger, 0.4, accuracy: 0.01)
            XCTAssertTrue(input.buttons[.r2])
            XCTAssertFalse(input.buttons[.l2])
        }
    }

    func testMakersPutPedalsOnDifferentAxes() throws {
        var g920 = try wheel(0xC262)
        var t300 = DrivingWheel(model: try XCTUnwrap(model(0x044F, 0xB66E, "Thrustmaster T300RS")))
        g920.take(255, of: z, range: 0 ... 255)
        g920.take(0, of: y, range: 0 ... 255)
        XCTAssertEqual(g920.nextInput(steersDpad: false).analog.rightTrigger, 1)
        XCTAssertEqual(g920.nextInput(steersDpad: false).analog.leftTrigger, 0)
        t300.take(1023, of: y, range: 0 ... 1023)
        t300.take(0, of: y, range: 0 ... 1023)
        XCTAssertEqual(t300.nextInput(steersDpad: false).analog.leftTrigger, 1)
        t300.take(1, of: .button(1), range: 0 ... 1)
        XCTAssertTrue(t300.nextInput(steersDpad: false).buttons[.r])
    }

    func testPedalsInTheMiddleAreNotDown() throws {
        var g29 = try wheel(0xC24F)
        g29.take(127, of: z, range: 0 ... 255)
        XCTAssertEqual(g29.nextInput(steersDpad: false).analog.rightTrigger, 0, "as some are until first touched")
        g29.take(255, of: z, range: 0 ... 255)
        XCTAssertEqual(g29.nextInput(steersDpad: false).analog.rightTrigger, 0)
        g29.take(127, of: z, range: 0 ... 255)
        XCTAssertEqual(g29.nextInput(steersDpad: false).analog.rightTrigger, 0.5, accuracy: 0.01)
    }

    func testOnlyShiftersShift() throws {
        var forceGT = try wheel(0xC29A)
        for button in [14, 16] { forceGT.take(1, of: .button(button), range: 0 ... 1) }
        for _ in 0 ..< 20 { XCTAssertEqual(forceGT.nextInput(steersDpad: false).buttons, JoypadState(), "its dial") }
    }

    func testOldWheelsHaveBothPedalsOnOneAxis() throws {
        var old = try wheel(0xC294)
        XCTAssertEqual(old.nextInput(steersDpad: false).analog.rightTrigger, 0)
        old.take(0, of: y, range: 0 ... 254)
        XCTAssertEqual(old.nextInput(steersDpad: false).analog.rightTrigger, 1)
        XCTAssertEqual(old.nextInput(steersDpad: false).analog.leftTrigger, 0)
        old.take(254, of: y, range: 0 ... 254)
        XCTAssertEqual(old.nextInput(steersDpad: false).analog.leftTrigger, 1)
    }

    func testPaddlesShiftAndTheHatIsTheDpad() throws {
        var g29 = try wheel(0xC24F)
        g29.take(1, of: .button(4), range: 0 ... 1)
        g29.take(1, of: .hat, range: 0 ... 7)
        XCTAssertEqual(g29.nextInput(steersDpad: false).buttons, JoypadState([.r, .up, .right]))
        g29.take(0, of: .button(4), range: 0 ... 1)
        g29.take(8, of: .hat, range: 0 ... 7)
        XCTAssertEqual(g29.nextInput(steersDpad: false).buttons, JoypadState())
    }

    func testSteeringIsTheDpadOfConsolesWithoutSticks() throws {
        var g29 = try wheel(0xC24F)
        g29.take(0, of: x, range: 0 ... 65535)
        XCTAssertFalse(g29.nextInput(steersDpad: false).buttons[.left])
        XCTAssertTrue(g29.nextInput(steersDpad: true).buttons[.left])
    }

    func testAShifterWithPlacesPressesOncePerGear() throws {
        var g29 = try wheel(0xC24F)
        func move(from: Int?, to gear: Int?) {
            if let from { g29.take(0, of: .button(11 + from), range: 0 ... 1) }
            if let gear { g29.take(1, of: .button(11 + gear), range: 0 ... 1) }
        }
        func presses(of button: JoypadButton) -> Int {
            let held = (0 ..< 60).map { _ in g29.nextInput(steersDpad: false).buttons[button] }
            return zip([false] + held, held).filter { !$0 && $1 }.count
        }
        move(from: nil, to: 1)
        XCTAssertEqual(presses(of: .r), 0, "where it was when the game started")
        move(from: 1, to: nil)
        move(from: nil, to: 3)
        XCTAssertEqual(presses(of: .r), 2)
        move(from: 3, to: 2)
        XCTAssertEqual(presses(of: .l), 1)
    }
}

final class WheelSeatingTests: XCTestCase {
    private let pad = GamepadID(kind: "dualSense", number: 1), wheel = GamepadID(kind: GamepadID.wheelKind, number: 1)

    private func players(choices: [Int: InputDevice] = [:], wheelsFirst: Bool) -> [GamepadID?] {
        let layout = PlayerInputLayout(player: 1, device: .gamepad(kind: "dualSense"), sources: [0: [0]])
        return DeviceSeating(playerCount: 2, gamepads: [pad, wheel], choices: choices, layouts: [layout], wheelsFirst: wheelsFirst).seats.map(\.gamepad)
    }

    func testWheelsComeFirstWhereTheGameIsDriven() {
        XCTAssertEqual(players(wheelsFirst: true), [wheel, pad])
        XCTAssertEqual(players(wheelsFirst: false), [pad, wheel])
    }

    func testAChoiceComesBeforeTheWheel() {
        XCTAssertEqual(players(choices: [1: .gamepad(pad)], wheelsFirst: true), [pad, wheel])
    }
}
