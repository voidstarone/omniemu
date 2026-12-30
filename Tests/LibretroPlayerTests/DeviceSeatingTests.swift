import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class DeviceSeatingTests: XCTestCase {
    private let sony = GamepadID(kind: "dualSense", number: 1), other = GamepadID(kind: "standard", number: 1)

    private func seats(
        _ count: Int = 2, pads: [GamepadID] = [], choices: [Int: InputDevice] = [:], layouts: [PlayerInputLayout] = []
    ) -> [DeviceSeating.Seat] {
        DeviceSeating(playerCount: count, gamepads: pads, choices: choices, layouts: layouts).seats
    }

    func testWithoutChoicesTheKeyboardHelpsTheFirstPlayer() {
        let seats = seats(pads: [sony, other])
        XCTAssertEqual(seats.map(\.gamepad), [sony, other])
        XCTAssertEqual(seats.map(\.keyboard), [.standardKeys, nil])
    }

    func testAPadMorePlayersThanKnownStillPlays() {
        XCTAssertEqual(seats(1, pads: [sony, other]).map(\.gamepad), [sony, other])
    }

    func testTwoPlayersShareTheKeyboardByHalves() {
        for choices in [[1: InputDevice.keyboard, 2: .keyboard], [2: .keyboard]] {
            let seats = seats(choices: choices)
            XCTAssertEqual(seats.map(\.keyboard), [.leftKeys, .rightKeys])
        }
        let left = Set(PlayerInputLayout.leftKeys.sources.values.joined()), right = Set(PlayerInputLayout.rightKeys.sources.values.joined())
        XCTAssertTrue(left.isDisjoint(with: right))
        XCTAssertTrue(left.union(right).isDisjoint(with: PlayerInputLayout.reservedKeys))
    }

    func testKeysThatDoNotClashAreKept() {
        let own = [
            PlayerInputLayout(player: 1, device: .keyboard, sources: [0: [0]]),
            PlayerInputLayout(player: 2, device: .keyboard, sources: [0: [1]]),
        ]
        XCTAssertEqual(seats(choices: [1: .keyboard, 2: .keyboard], layouts: own).map(\.keyboard), own)
    }

    func testAPlayerWithAPadLeavesTheKeyboardToWhoeverChoseIt() {
        let seats = seats(pads: [sony], choices: [2: .keyboard])
        XCTAssertEqual(seats.map(\.gamepad), [sony, nil])
        XCTAssertNil(seats[0].keyboard)
        XCTAssertEqual(seats[1].keyboard?.sources, PlayerInputLayout.standardKeys.sources)
    }

    func testChosenPadsComeBeforeTheSettings() {
        let layouts = [PlayerInputLayout(player: 1, device: .gamepad(kind: "dualSense"), sources: [0: [0]])]
        XCTAssertEqual(seats(pads: [other, sony], layouts: layouts).map(\.gamepad), [sony, other])
        XCTAssertEqual(seats(pads: [other, sony], choices: [2: .gamepad(sony)], layouts: layouts).map(\.gamepad), [other, sony])
    }

    func testAPlayerWithNothingGetsNothing() {
        let seats = seats(pads: [sony], choices: [1: InputDevice.none])
        XCTAssertEqual(seats.map(\.gamepad), [nil, sony])
        XCTAssertEqual(seats.map { $0.keyboard == nil }, [true, true])
        XCTAssertNil(self.seats(choices: [1: .gamepad(sony)])[0].gamepad, "it is not connected")
    }

    func testThePlayerCountComesFromTheCommandLine() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--players", "4"], support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(options.playerCount, 4)
        XCTAssertNil(options.multitaps)
    }

    func testMultitapsGoInOnlyForPlayersWhoNeedThem() throws {
        let plugs = [
            MultitapPlug(firstPlayer: 6, options: ["tap": "both"]), MultitapPlug(firstPlayer: 3, devices: [1: 257], options: ["tap": "one"]),
        ]
        func options(_ last: Int, _ arguments: [String]) throws -> PlayerOptions {
            var options = try PlayerOptions(
                arguments: ["--core", "/c", "--game", "/g", "--device", "1=1"] + arguments, support: URL(fileURLWithPath: "/s")
            )
            options.plugMultitaps(upTo: last)
            return options
        }
        let all = plugs.flatMap { $0.arguments }
        let two = try options(2, all), three = try options(3, all), eight = try options(8, all), off = try options(4, ["--multitap", "off"])
        XCTAssertEqual([two, three, eight, off].map(\.devices), [[1: 1], [1: 257], [1: 257], [1: 1]])
        XCTAssertEqual([two, three, eight, off].map { $0.coreOptions["tap"] }, [nil, "one", "both", nil])
        XCTAssertEqual([two, three, eight, off].map { $0.multitaps?.lastPlace }, [2, 5, .max, 2])
        XCTAssertEqual(off.multitaps?.isOff, true)
        for text in ["", "3", "x:1=1", "3:1", "3:1=a"] {
            XCTAssertThrowsError(try options(2, ["--multitap", text]), text)
        }
    }

    func testTheMouseLooksWithTheChosenStick() {
        for stick in AnalogStick.allCases {
            var held = KeysAndMouse(keys: [13], mouseButtons: [0])
            held.motion.move(x: 4, y: -4)
            held.motion.nextFrame()
            let layout = seats(choices: [1: .keyboardAndMouse(stick)])[0].keyboard
            let input = layout?.input(from: held) ?? PlayerInput()
            let (look, move) = stick == .right ? (input.analog.right, input.analog.left) : (input.analog.left, input.analog.right)
            XCTAssertGreaterThan(look.x, 0.2)
            XCTAssertEqual(look.y, look.x, accuracy: 1e-5)
            XCTAssertEqual(move, SIMD2(0, 1), "W")
            XCTAssertTrue(input.buttons[.r])
        }
    }

    func testAMouseBoundInTheSettingsIsNotLostInTheDeadZoneEither() {
        let layout = PlayerInputLayout(player: 1, device: .keyboard, sources: [
            20: [MouseSource.right.number], 21: [MouseSource.left.number], 16: [2],
        ])
        var held = KeysAndMouse(keys: [2])
        XCTAssertEqual(layout.input(from: held).analog.right, SIMD2())
        held.motion.move(x: 2, y: 0)
        held.motion.nextFrame()
        let input = layout.input(from: held)
        XCTAssertGreaterThan(input.analog.right.x, 0.2)
        XCTAssertEqual(input.analog.left, SIMD2(1, 0), "keys push all the way, as ever")
    }

    func testAMouseAtRestPushesNothingAndAFastOneNoFurtherThanAStickGoes() {
        var analog = AnalogState()
        analog.skipDeadZone(of: .right)
        XCTAssertEqual(analog.right, SIMD2())
        analog.right = SIMD2(1, 0)
        analog.skipDeadZone(of: .right)
        XCTAssertEqual(analog.right.x, 1, accuracy: 1e-5)
    }

    func testSomebodyElseCanPlayBesideTheMouse() {
        let seats = seats(choices: [1: .keyboard, 2: .keyboardAndMouse(.right)])
        XCTAssertEqual(seats[0].keyboard?.sources, PlayerInputLayout.rightKeys.sources)
        XCTAssertEqual(seats[1].keyboard?.sources, PlayerInputLayout.mouseLook(with: .right).sources)
        let one = Set(PlayerInputLayout.rightKeys.sources.values.joined())
        XCTAssertTrue(one.isDisjoint(with: Set(PlayerInputLayout.mouseLook(with: .left).sources.values.joined())))
    }
}
