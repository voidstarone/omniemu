import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

private let desk = ConnectedKeyboard(
    id: .external(.init(vendorID: 0x4C, productID: 0x26C, locationID: 1)), name: .external("Magic Keyboard")
)
private let own = ConnectedKeyboard(id: .builtIn, name: .builtIn)

/// Giving players a keyboard each, from the game's window and in Preferences.
@MainActor
final class OwnKeyboardTests: XCTestCase {
    private struct NoLayers: LayerHosting {
        func layer(showing contextID: UInt32) -> CALayer? { nil }
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class FakeReader: KeyboardReading {
        var onChange: (([KeyboardID: Set<Int>]) -> Void)?
        var isAllowed = true
        private(set) var isReading = false
        func start() -> Bool {
            isReading = isAllowed
            return isAllowed
        }
        func stop() { isReading = false }
    }

    private struct Codes: KeyNaming {
        func name(of key: KeyInput) -> String { String(key.code) }
    }

    private struct Finder: PadFinder {
        var found: [ConnectedPad] = []
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { found }
    }

    private struct Lister: KeyboardListing {
        func keyboards() -> [ConnectedKeyboard] { [own, desk] }
    }

    private let reader = FakeReader()
    private let notifications = NotificationCenter()
    private var sent: [HostMessage] = []

    private func makeGame() -> (HostedGameView, NSWindow) {
        let game = HostedGameView(showsPointer: false, keyboards: reader, hosting: NoLayers(), notifications: notifications) {
            self.sent.append($0)
        }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = game
        return (game, window)
    }

    func testKeyboardsAreReadOnlyWhileTheGameHasThem() {
        let (game, window) = makeGame()
        notifications.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertFalse(reader.isReading, "nobody has a keyboard to themselves")
        game.tellsKeyboardsApart = true
        XCTAssertTrue(reader.isReading)
        reader.onChange?([.builtIn: [6]])
        XCTAssertEqual(sent.last, .input(HeldInput(keyboards: [.builtIn: [6]])))
        notifications.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(reader.isReading)
        XCTAssertEqual(sent.last, .input(HeldInput()))
        notifications.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(reader.isReading)
        game.tellsKeyboardsApart = false
        XCTAssertFalse(reader.isReading)
    }

    func testWithoutPermissionEveryoneKeepsAllKeys() {
        reader.isAllowed = false
        let (game, window) = makeGame()
        var blocked: [Bool] = []
        game.onInputBlocked = { blocked.append($0) }
        game.tellsKeyboardsApart = true
        XCTAssertEqual(blocked, [true])
        XCTAssertEqual(sent, [])
        withExtendedLifetime(window) {}
    }

    func testKeysAreCountedByKeyboard() {
        var held = HeldKeyboards<Int>()
        held.add(1, of: desk.id)
        held.add(2, of: desk.id)
        held.add(3, of: .builtIn)
        held.change(6, on: 1, isDown: true)
        held.change(7, on: 2, isDown: true)
        held.change(6, on: 3, isDown: true)
        XCTAssertEqual(held.keys, [desk.id: [6, 7], .builtIn: [6]])
        held.change(6, on: 1, isDown: false)
        held.remove(2)
        XCTAssertEqual(held.keys, [desk.id: [], .builtIn: [6]])
        held.change(55, on: 3, isDown: true)
        held.change(12, on: 1, isDown: true)
        XCTAssertEqual(held.keys[desk.id], [], "Command-Q is not for the game")
    }

    func testKeysHaveTheNumbersOfTheMac() {
        let expected: [UInt32: Int] = [
            0x04: 0, 0x1D: 6, 0x1E: 18, 0x27: 29, 0x28: 36, 0x2C: 49, 0x38: 44, 0x3A: 122, 0x45: 111, 0x4F: 124, 0x50: 123,
            0x51: 125, 0x52: 126, 0x59: 83, 0x62: 82, 0x64: 10, 0xE0: 59, 0xE5: 60, 0xE7: 54,
        ]
        for (usage, key) in expected { XCTAssertEqual(KeyboardUsage.keyCode(of: usage), key, String(usage, radix: 16)) }
        XCTAssertNil(KeyboardUsage.keyCode(of: 1))
        XCTAssertNil(KeyboardUsage.keyCode(of: .max))
    }

    func testTheGamesMenuOffersEachKeyboard() {
        let player = RemotePlayer(PlayerDescription(
            title: "G", usesGuns: false, isLinked: false, filters: [], filter: .pixels, volume: 1
        )) { _ in }
        player.devices = PlayerDevices(
            players: [.init(number: 1, usesKeyboard: true), .init(number: 2, choice: .oneKeyboard(desk.id), keyboard: desk.id)],
            keyboards: [own, desk]
        )
        XCTAssertTrue(player.devices.tellsKeyboardsApart)
        let menu = ControlsMenu(player: player, keyNames: Codes())
        menu.refill()
        XCTAssertEqual(menu.items.map(\.title), ["Player 1: Keyboard", "Player 2: Magic Keyboard"])
        let choices = menu.items[1].submenu?.items ?? []
        XCTAssertEqual(choices.map(\.title), [
            "Automatic", "Keyboard", "Keyboard and Mouse (Right Stick)", "Keyboard and Mouse (Left Stick)",
            "Built-in Keyboard", "Built-in Keyboard and Mouse (Right Stick)", "Built-in Keyboard and Mouse (Left Stick)",
            "Magic Keyboard", "Magic Keyboard and Mouse (Right Stick)", "Magic Keyboard and Mouse (Left Stick)", "None", "", "Next Device",
        ])
        XCTAssertEqual(choices.filter { $0.state == .on }.map(\.title), ["Magic Keyboard"])
        player.isInputBlocked = true
        menu.refill()
        XCTAssertEqual(menu.items.last?.title, "Allow Input Monitoring to Tell Keyboards and Mice Apart…")
        player.devices.keyboards = [own]
        XCTAssertFalse(player.devices.options(for: 1).contains(.oneKeyboard(.builtIn)), "nothing to tell apart")
        player.devices.keyboards = [own, desk]
        player.devices.keyboard = .computer
        XCTAssertFalse(player.devices.options(for: 1).contains(.oneKeyboard(.builtIn)))
    }

    func testChoicesInPreferencesReachThePlayer() throws {
        let finder = KeyboardPadFinderImpl(pads: Finder(), keyboards: Lister())
        let found = finder.pads(seenBy: TestPads.builtInPlayStation, executable: "")
        XCTAssertEqual(found.map(\.reference.title), ["Keyboard and Mouse", "Built-in Keyboard", "Magic Keyboard"])
        XCTAssertEqual(found[2].vendorID, 0x4C)
        XCTAssertEqual(finder.pads(seenBy: .duckStation, executable: ""), [])

        let store = PadLayoutStore(
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
        )
        store.setPad(found[2].reference, forPlayer: 2, playing: "psx")
        XCTAssertEqual(store.pad(forPlayer: 1, playing: "psx", emulator: TestPads.builtInPlayStation), .keyboard, "the others are left")
        func layouts() -> [PlayerInputLayout] {
            let players = PadLaunchLayoutsImpl(store: store, finder: finder).players(
                for: TestPads.game(emulator: BackendID.libretro, console: "psx"), emulator: TestPads.builtInPlayStation, executable: ""
            )
            return LibretroPadLayouts.arguments(for: players).compactMap { PlayerInputLayout($0) }
        }
        XCTAssertEqual(layouts().map(\.keyboard), [nil, desk.id])
        store.setPad(found[1].reference, forPlayer: 1, playing: "psx")
        XCTAssertEqual(layouts().map(\.keyboard), [.builtIn, desk.id])
        store.setPad(found[2].reference, forPlayer: 1, playing: "psx")
        XCTAssertNil(store.pad(forPlayer: 2, playing: "psx"), "one keyboard, one player")
    }
}
