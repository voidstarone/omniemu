import PlayerControl
import XCTest
@testable import LibretroPlayerLib

/// Players with a mouse each.
final class OwnMouseTests: XCTestCase {
    private typealias Candidate = ComputerKeyboard.Candidate
    private let left = MouseID(vendorID: 1, productID: 1, locationID: 1), right = MouseID(vendorID: 1, productID: 1, locationID: 2)

    func testAMouseReachesOnlyItsPlayer() {
        var held = KeysAndMouse(mouseButtons: [0, 1])
        held.motion.move(x: 100, y: 0)
        XCTAssertEqual(held.on(mouse: left), held, "not told apart, everyone gets all")
        held.hold([left: [0], right: [1]])
        held.move(left, x: 100, y: 0)
        held.move(right, x: -100, y: 0)
        held.nextFrame()
        XCTAssertEqual(held.on(mouse: left).mouseButtons, [0])
        XCTAssertGreaterThan(held.on(mouse: left).motion.push.x, 0)
        XCTAssertEqual(held.besides(mice: [left]).mouseButtons, [1])
        XCTAssertLessThan(held.besides(mice: [left]).motion.push.x, 0)
        XCTAssertEqual(held.besides(mice: []).mouseButtons, [0, 1])
        held.hold([left: []])
        XCTAssertGreaterThan(held.on(mouse: left).motion.push.x, 0, "a button does not stop the movement")
        XCTAssertEqual(held.on(mouse: right).motion, MouseMotion(), "unplugged")
        XCTAssertNil(held.withoutMouse.mice)
    }

    func testMiceThatAreLeftMoveTogether() {
        let third = MouseID(vendorID: 2, productID: 1, locationID: 3)
        var held = KeysAndMouse()
        held.hold([left: [], right: [], third: []])
        held.move(left, x: 3, y: 0)
        held.move(right, x: 0, y: 4)
        held.move(third, x: 900, y: 900)
        held.nextFrame()
        XCTAssertEqual(held.besides(mice: [third]).motion.steps, SIMD2(3, 4))
    }

    func testOnlyThoseWhoUseAMouseTakeOne() {
        let seating = DeviceSeating(
            playerCount: 3, gamepads: [],
            choices: [1: .keyboardAndMouse(.right), 2: .oneKeyboardAndMouse(.builtIn, .left), 3: .oneKeyboard(.external(left))],
            layouts: [], connectedKeyboards: [.builtIn, .external(left)], mice: [1: left, 2: right, 3: left]
        )
        XCTAssertEqual(seating.seats.map(\.ownMouse), [left, right, nil])
        XCTAssertEqual(seating.seats.map(\.ownKeyboard), [nil, .builtIn, .external(left)])
        XCTAssertEqual(seating.seats[1].keyboard?.sources, PlayerInputLayout.mouseLook(with: .left).sources)
        XCTAssertEqual(seating.seats[2].keyboard?.sources, PlayerInputLayout.standardKeys.sources)
    }

    func testDevicesOnlyOneCanHaveClash() {
        let one = InputDevice.oneKeyboard(.builtIn)
        XCTAssertTrue(one.clashes(with: .oneKeyboardAndMouse(.builtIn, .right)))
        XCTAssertFalse(one.clashes(with: .oneKeyboard(.external(left))))
        XCTAssertFalse(InputDevice.keyboard.clashes(with: .keyboard))
        XCTAssertFalse(InputDevice.none.clashes(with: InputDevice.none))
        XCTAssertEqual(InputDevice.oneKeyboardAndMouse(.builtIn, .left).withoutMouse, one)
    }

    func testTheCommandLineNamesMice() throws {
        let arguments = ["--core", "/c", "--game", "/g"] + MouseOption.arguments(for: [2: right, 1: left])
        let options = try PlayerOptions(arguments: arguments, support: URL(fileURLWithPath: "/s"))
        XCTAssertEqual(options.mice, [1: left, 2: right])
        for text in ["", "1", "0:1-1-1-", "1:x"] { XCTAssertNil(MouseOption.parse(text), text) }
    }

    func testMiceAreListedWithoutTheTrackpad() {
        func mouse(_ name: String, _ place: Int, builtIn: Bool = false, virtual: Bool = false) -> Candidate {
            Candidate(name: name, isBuiltIn: builtIn, isKeyboard: false, vendorID: 1, productID: 1, locationID: place, isVirtual: virtual, isMouse: true)
        }
        let keys = Candidate(name: "G Pro", isKeyboard: true, vendorID: 1, productID: 1, locationID: 1)
        let mice = ConnectedMouse.all(among: [
            mouse("Trackpad", 9, builtIn: true), mouse("Made up", 8, virtual: true), mouse("G Pro", 2), mouse("G Pro", 1), mouse("G Pro", 1), keys,
        ])
        XCTAssertEqual(mice, [ConnectedMouse(id: left, name: "G Pro 1"), ConnectedMouse(id: right, name: "G Pro 2")])
    }
}
