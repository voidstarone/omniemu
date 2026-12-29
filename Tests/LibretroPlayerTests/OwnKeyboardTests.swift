import PlayerControl
import XCTest
@testable import LibretroPlayerLib

/// Players with a keyboard each.
final class OwnKeyboardTests: XCTestCase {
    private typealias Candidate = ComputerKeyboard.Candidate

    private func keyboard(_ place: Int, serial: String? = nil, model: Int = 1) -> KeyboardID {
        .external(.init(vendorID: 0x4C, productID: model, locationID: place, serial: serial))
    }

    private func seats(
        _ choices: [Int: InputDevice] = [:], layouts: [PlayerInputLayout] = [], connected: [KeyboardID]
    ) -> DeviceSeating {
        DeviceSeating(playerCount: 2, gamepads: [], choices: choices, layouts: layouts, connectedKeyboards: connected)
    }

    func testEachPlayerHasAllKeysOfTheirOwnKeyboard() {
        let seating = seats([1: .oneKeyboard(.builtIn), 2: .oneKeyboard(keyboard(1))], connected: [.builtIn, keyboard(1)])
        XCTAssertEqual(seating.seats.map(\.ownKeyboard), [.builtIn, keyboard(1)])
        XCTAssertEqual(seating.seats.map(\.keyboard?.sources), Array(repeating: PlayerInputLayout.standardKeys.sources, count: 2))
        XCTAssertFalse(seating.isKeyboardShared)
    }

    func testTheFirstPlayerHasTheKeyboardsThatAreLeft() {
        let seating = seats([2: .oneKeyboard(keyboard(1))], connected: [.builtIn, keyboard(1)])
        XCTAssertEqual(seating.seats.map(\.ownKeyboard), [nil, keyboard(1)])
        XCTAssertEqual(seating.seats[0].keyboard, .standardKeys)
    }

    func testAMissingKeyboardIsNobodys() {
        let seating = seats([2: .oneKeyboard(keyboard(1))], connected: [.builtIn])
        XCTAssertNil(seating.seats[1].keyboard)
        XCTAssertNil(seating.seats[1].ownKeyboard)
    }

    func testTheSettingsGiveKeyboardsToo() {
        let layouts = [
            PlayerInputLayout(player: 1, device: .keyboard, keyboard: .builtIn, sources: [0: [1]]),
            PlayerInputLayout(player: 2, device: .keyboard, keyboard: keyboard(1), sources: [0: [1]]),
        ]
        XCTAssertEqual(seats(layouts: layouts, connected: [.builtIn, keyboard(1)]).seats.map(\.keyboard), layouts)
        let alone = seats(layouts: layouts, connected: [keyboard(1)]).seats
        XCTAssertNil(alone[0].ownKeyboard)
        XCTAssertEqual(alone[0].keyboard?.sources, [0: [1]], "the first player is never without keys")
        let chosen = seats([2: .oneKeyboard(.builtIn)], layouts: layouts, connected: [.builtIn, keyboard(1)]).seats
        XCTAssertEqual(chosen.map(\.ownKeyboard), [nil, .builtIn], "the game's own menu comes first")
    }

    func testKeysReachOnlyTheirPlayer() {
        let held = KeysAndMouse(keys: [6, 7], keyboards: [.builtIn: [6], keyboard(1): [7]], mouseButtons: [0])
        XCTAssertEqual(held.on(keyboard(1)).keys, [7])
        XCTAssertEqual(held.on(keyboard(2)).keys, [])
        XCTAssertEqual(held.besides([keyboard(1)]).keys, [6])
        XCTAssertEqual(held.besides([]).keys, [6, 7])
        XCTAssertEqual(held.withoutMouse.on(.builtIn).keys, [6])
        XCTAssertEqual(KeysAndMouse(keys: [6]).on(.builtIn).keys, [6], "not told apart, everyone gets all")
    }

    func testAKeyboardIsFoundWhereverItIsPluggedIn() {
        let connected = [keyboard(5, serial: "b"), keyboard(6, serial: "a"), keyboard(7, model: 2)]
        XCTAssertEqual(
            connected.matching([1: keyboard(1, serial: "a"), 2: keyboard(5, serial: "b"), 3: keyboard(1, model: 2), 4: .builtIn]),
            [1: connected[1], 2: connected[0], 3: connected[2]]
        )
        XCTAssertEqual([keyboard(1, serial: "0"), keyboard(2, serial: "0")].matching([1: keyboard(2, serial: "0")]), [1: keyboard(2, serial: "0")])
    }

    func testAnIDSurvivesTheCommandLine() throws {
        for id in [.builtIn, keyboard(0x1410_0000), keyboard(3, serial: "a:b-c=ü;")] {
            XCTAssertEqual(KeyboardID(text: id.text), id)
            let layout = PlayerInputLayout(player: 2, device: .keyboard, keyboard: id, sources: [0: [6]])
            XCTAssertEqual(PlayerInputLayout(try XCTUnwrap(layout.arguments.last)), layout)
        }
        for text in ["", "1-2-3", "1-2-3-4", "1-2-3-zz", "x-2-3-"] { XCTAssertNil(KeyboardID(text: text), text) }
    }

    func testEveryKeyboardIsListedOnce() {
        let twin = { Candidate(name: "K2", isKeyboard: true, vendorID: 5, productID: 5, locationID: $0) }
        let devices = [
            Candidate(name: "Mouse", isKeyboard: true, vendorID: 1, productID: 1), Candidate(name: "Mouse", isKeyboard: false, vendorID: 1, productID: 1),
            twin(2), twin(1), twin(1),
            Candidate(name: "Touch Bar", isBuiltIn: true, isKeyboard: true, vendorID: 2, productID: 2, isVirtual: true),
            Candidate(name: "Internal", isBuiltIn: true, isKeyboard: true, vendorID: 0, productID: 0),
            Candidate(name: "Internal", isBuiltIn: true, isKeyboard: false, vendorID: 0, productID: 0),
        ]
        let keyboards = ConnectedKeyboard.all(among: devices)
        XCTAssertEqual(keyboards.map(\.name), [.builtIn, .external("K2 1"), .external("K2 2"), .external("Mouse")])
        XCTAssertEqual(keyboards[1].id, twin(1).id)
    }
}
