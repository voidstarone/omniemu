import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

private let left = ConnectedMouse(id: .init(vendorID: 1, productID: 1, locationID: 1), name: "G Pro")
private let right = ConnectedMouse(id: .init(vendorID: 2, productID: 1, locationID: 2), name: "MX")

/// Giving players a mouse each.
@MainActor
final class OwnMouseTests: XCTestCase {
    private struct NoLayers: LayerHosting {
        func layer(showing contextID: UInt32) -> CALayer? { nil }
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class FakeReader: MouseReading {
        var onButtons: (([MouseID: Set<Int>]) -> Void)?
        var onMove: ((MouseID, Double, Double) -> Void)?
        private(set) var isReading = false
        func start() -> Bool {
            isReading = true
            return true
        }
        func stop() { isReading = false }
    }

    private struct Codes: KeyNaming {
        func name(of key: KeyInput) -> String { String(key.code) }
    }

    func testMiceAreReadOnlyWhileTheGameHasThem() {
        let reader = FakeReader(), notifications = NotificationCenter()
        var sent: [HostMessage] = []
        let game = HostedGameView(showsPointer: false, mice: reader, hosting: NoLayers(), notifications: notifications) { sent.append($0) }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = game
        game.tellsMiceApart = true
        XCTAssertTrue(reader.isReading)
        reader.onButtons?([left.id: [0]])
        reader.onMove?(left.id, 3, -2)
        XCTAssertEqual(sent.suffix(2), [.input(HeldInput(mice: [left.id: [0]])), .oneMouseMoved(left.id, x: 3, y: -2)])
        game.passesMouse = false
        XCTAssertEqual(sent.last, .input(HeldInput(mice: [left.id: []])), "the controls are shown")
        let count = sent.count
        reader.onButtons?([left.id: [1]])
        reader.onMove?(left.id, 1, 1)
        XCTAssertEqual(sent.count, count)
        notifications.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(reader.isReading)
        XCTAssertEqual(sent.last, .input(HeldInput()))
    }

    func testWhatAMouseReports() {
        func event(_ page: UInt32, _ usage: UInt32, _ value: Int, relative: Bool = true) -> MouseEvent? {
            MouseEvent(usagePage: page, usage: usage, value: value, isRelative: relative)
        }
        XCTAssertEqual(event(9, 2, 1), .button(1, isDown: true))
        XCTAssertEqual(event(1, 0x30, -5), .move(SIMD2(-5, 0)))
        XCTAssertNil(event(1, 0x30, 500, relative: false), "a gun's aim")
        XCTAssertNil(event(1, 0x38, 1), "the wheel")

        var mice = HeldMice<Int>()
        mice.add(1, of: left.id)
        mice.add(2, of: left.id)
        mice.add(3, of: right.id)
        mice.take(.button(0, isDown: true), from: 1)
        mice.take(.button(1, isDown: true), from: 2)
        mice.take(.move(SIMD2(2, 0)), from: 1)
        mice.take(.move(SIMD2(0, 3)), from: 2)
        mice.take(.move(SIMD2(9, 9)), from: 4)
        XCTAssertEqual(mice.buttons, [left.id: [0, 1], right.id: []])
        XCTAssertEqual(mice.takeMoves(), [left.id: SIMD2(2, 3)])
        XCTAssertFalse(mice.hasMoved)
        mice.remove(1)
        XCTAssertEqual(mice.buttons[left.id], [1])
    }

    func testTheMenuGivesEveryoneAMouse() throws {
        var sent: [HostMessage] = []
        let player = RemotePlayer(PlayerDescription(
            title: "G", usesGuns: false, isLinked: false, filters: [], filter: .pixels, volume: 1
        )) { sent.append($0) }
        player.devices = PlayerDevices(
            players: [
                .init(number: 1, choice: .keyboardAndMouse(.right), usesKeyboard: true, usesMouse: true),
                .init(number: 2, choice: .oneKeyboardAndMouse(.builtIn, .right), keyboard: .builtIn, usesMouse: true, mouseChoice: right.id, mouse: right.id),
                .init(number: 3),
            ],
            keyboards: [ConnectedKeyboard(id: .builtIn, name: .builtIn)], mice: [left, right]
        )
        XCTAssertTrue(player.devices.tellsMiceApart)
        let menu = ControlsMenu(player: player, keyNames: Codes())
        menu.refill()
        XCTAssertEqual(menu.items[1].title, "Player 2: Built-in Keyboard and Mouse (Right Stick) + MX")
        let choices = menu.items[1].submenu?.items ?? []
        let start = try XCTUnwrap(choices.firstIndex { $0.title == "Mouse" })
        XCTAssertEqual(choices[start...].prefix(4).map(\.title), ["Mouse", "Automatic", "G Pro", "MX"])
        XCTAssertEqual(choices[start + 3].state, .on)
        NSApp.sendAction(try XCTUnwrap(choices[start + 2].action), to: choices[start + 2].target, from: choices[start + 2])
        XCTAssertEqual(sent, [.assignMouse(left.id, player: 2)])
        XCTAssertFalse(try XCTUnwrap(menu.items[2].submenu).items.contains { $0.title == "Mouse" }, "they use none")

        XCTAssertTrue(player.devices.isMouseFree(for: 3), "there is another")
        player.devices.mice = [left]
        XCTAssertFalse(player.devices.isMouseFree(for: 3))
    }

    func testChoicesInPreferencesReachThePlayer() {
        let store = PadLayoutStore(
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
        )
        store.setMouse(left, forPlayer: 1)
        store.setMouse(right, forPlayer: 2)
        XCTAssertEqual(store.mice, [1: left.id, 2: right.id])
        store.setMouse(left, forPlayer: 2)
        XCTAssertEqual(store.mice, [2: left.id], "one mouse, one player")
        store.setMouse(nil, forPlayer: 2)
        XCTAssertEqual(store.mice, [:])
    }
}
