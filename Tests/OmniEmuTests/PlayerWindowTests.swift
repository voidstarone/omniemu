import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
private final class FakeConnection: PlayerConnecting {
    private(set) var sent: [HostMessage] = []
    private(set) var report: (@MainActor (PlayerReport) -> Void)?
    func send(_ message: HostMessage) { sent.append(message) }
    func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void) { report = onReport }
}

@MainActor
private final class FakeWindow: PlayerWindowShowing {
    var isInFront = false {
        didSet { onFrontChange?() }
    }
    var onFrontChange: (() -> Void)?
    var onQuit: (() -> Void)?
    private(set) var reports: [PlayerReport] = []
    private(set) var isShown = false
    func receive(_ report: PlayerReport) { reports.append(report) }
    func show() { isShown = true }
    func close() { isShown = false }
}

@MainActor
private final class FakeApps: FrontmostAppObserver {
    var frontmostPID: Int32? = 1
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

private func gameDescription(guns: Bool = false, linked: Bool = false, states: StateSupport = .always) -> PlayerDescription {
    PlayerDescription(
        title: "Game", usesGuns: guns, stateSupport: states, isLinked: linked,
        filters: [.pixels, .crt], filter: .pixels, volume: 0.5
    )
}

@MainActor
final class PlayerWindowsTests: XCTestCase {
    private var made: [(window: FakeWindow, style: PlayerWindowStyle)] = []
    private var killed: [Int32] = []
    private var time = Date(timeIntervalSinceReferenceDate: 0)
    private let connection = FakeConnection()

    private func makeWindows() -> PlayerWindowsImpl {
        PlayerWindowsImpl(
            makeWindow: { _, style, _ in
                let window = FakeWindow()
                self.made.append((window, style))
                return window
            },
            forceQuit: { self.killed.append($0) },
            now: { self.time }
        )
    }

    func testTheWindowOpensWithTheGameAndGoesWithIt() {
        let windows = makeWindows()
        windows.gameStarted(pid: 7, connection: connection)
        XCTAssertTrue(windows.hostsGame(ofProcess: 7))
        XCTAssertTrue(made.isEmpty, "the core is still loading")
        connection.report?(.started(gameDescription()))
        let layer = PlayerReport.layer(SharedLayer(contextID: 3, start: 0, width: 1))
        connection.report?(layer)
        XCTAssertEqual(made.first?.window.isShown, true)
        XCTAssertEqual(made.first?.window.reports, [layer])
        windows.gameEnded(pid: 6)
        XCTAssertEqual(made.first?.window.isShown, true, "another process")
        windows.gameEnded(pid: 7)
        XCTAssertEqual(made.first?.window.isShown, false)
        XCTAssertFalse(windows.hostsGame(ofProcess: 7))
    }

    func testAFailureIsToldEvenAfterThePlayerEnded() {
        let windows = makeWindows()
        var failures: [String] = []
        windows.onLaunchFailed = { failures.append("\($0): \($1)") }
        windows.gameStarted(pid: 7, connection: connection)
        windows.gameEnded(pid: 7)
        connection.report?(.failed(title: "Game", reason: "no BIOS"))
        XCTAssertEqual(failures, ["Game: no BIOS"])
        connection.report?(.started(gameDescription()))
        XCTAssertTrue(made.isEmpty)
    }

    func testAGameGetsTimeToSaveBeforeItIsCutOff() {
        let windows = makeWindows()
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        let window = made[0].window
        window.onQuit?()
        window.onQuit?()
        XCTAssertEqual(connection.sent, [.quit])
        XCTAssertEqual(killed, [])
        time += PlayerWindowsImpl.timeToSave
        window.onQuit?()
        XCTAssertEqual(killed, [7])
    }

    func testOnlyOrdinaryGamesFromTheLibraryLeaveTheRestOfTheScreen() {
        XCTAssertEqual(PlayerWindowStyle(for: gameDescription(), isInCabinet: false), .window)
        XCTAssertEqual(PlayerWindowStyle(for: gameDescription(), isInCabinet: true), .screen)
        XCTAssertEqual(PlayerWindowStyle(for: gameDescription(linked: true), isInCabinet: false), .screen)
        XCTAssertEqual(PlayerWindowStyle(for: gameDescription(guns: true), isInCabinet: false), .screenForGuns)
    }

    /// The in-game overlay goes by the process in front.
    func testAGameInFrontPassesForItsOwnApp() {
        let windows = makeWindows(), apps = FakeApps()
        let observer = GameWindowFrontmostAppObserverImpl(apps: apps, windows: windows, ownPID: 1)
        var changes = 0
        observer.onChange = { changes += 1 }
        observer.start()
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        XCTAssertEqual(observer.frontmostPID, 1)
        made[0].window.isInFront = true
        XCTAssertEqual(observer.frontmostPID, 7)
        XCTAssertEqual(changes, 1)
        apps.frontmostPID = 2
        XCTAssertEqual(observer.frontmostPID, 2)
    }
}

@MainActor
final class RemotePlayerTests: XCTestCase {
    func testControlsReachThePlayer() {
        var sent: [HostMessage] = []
        let player = RemotePlayer(gameDescription()) { sent.append($0) }
        player.isPaused = true
        player.volume = 0.25
        player.filter = .crt
        player.load(SavedState(file: URL(fileURLWithPath: "/s/a b.state"), date: Date()))
        XCTAssertEqual(sent, [.paused(true), .volume(0.25), .filter(.crt), .loadState("a b.state"), .paused(false)])
        XCTAssertFalse(player.isPaused)
    }

    func testEveryMessageSurvivesThePipe() {
        let states = [SavedState(file: URL(fileURLWithPath: "/s/Ünï\n.state"), date: Date(timeIntervalSinceReferenceDate: 1.5))]
        let reports: [PlayerReport] = [
            .started(gameDescription(guns: true)), .layer(SharedLayer(contextID: 9, start: 0.5, width: 0.5)),
            .states(states, hasQuickState: true), .canUseStates(false), .failed(title: "A", reason: "line\nbreak"),
            .devices(PlayerDevices(
                players: [.init(number: 1, choice: .keyboard, usesKeyboard: true, specialKeys: [4: [13]]), .init(number: 2, choice: InputDevice.none)],
                gamepads: [.init(id: GamepadID(kind: "dualSense", number: 2), name: "Pad")]
            )),
        ]
        var reader = MessageLineReader<PlayerReport>()
        var read: [PlayerReport] = []
        for byte in reports.flatMap({ MessageLine.data($0) }) { read += reader.read(Data([byte])) }
        XCTAssertEqual(read, reports)
        XCTAssertEqual(reader.read(Data("noise\n".utf8)), [])
    }
}

@MainActor
final class StatesMenuTests: XCTestCase {
    private let kept = SavedState(file: URL(fileURLWithPath: "/s/a.state"), date: Date(timeIntervalSinceReferenceDate: 0))

    private func makeMenu(_ support: StateSupport) -> (menu: StatesMenu, player: RemotePlayer) {
        let player = RemotePlayer(gameDescription(states: support)) { _ in }
        player.keep([kept], hasQuickState: true)
        let menu = StatesMenu(player: player)
        menu.refill()
        menu.update()
        return (menu, player)
    }

    /// Of saving, the quick state, the kept one and deleting.
    private func enabled(_ menu: NSMenu) -> [Bool] {
        menu.items.filter { $0.submenu != nil || $0.action != nil }.map(\.isEnabled)
    }

    func testStatesAreGreyWhileTheCoreRefusesThem() {
        let (menu, player) = makeMenu(.whilePlaying)
        XCTAssertEqual(enabled(menu), [true, true, true, true])
        player.onChange = { [weak menu] in menu?.update() }
        player.isHeld = true
        player.learn(canUseStates: false)
        XCTAssertEqual(enabled(menu), [false, false, false, true], "the open menu, too; deleting always works")
        player.isHeld = false
        player.learn(canUseStates: false)
        menu.update()
        XCTAssertEqual(enabled(menu), [true, true, true, true], "too late an answer must not block the shortcuts")
    }

    func testACoreWithoutStatesNeverOffersThem() {
        let (menu, player) = makeMenu(.never)
        player.isHeld = true
        player.isHeld = false
        menu.update()
        XCTAssertEqual(enabled(menu), [false, false, false, true])
    }
}

@MainActor
final class HostedGameViewTests: XCTestCase {
    private struct PlainLayers: LayerHosting {
        func layer(showing contextID: UInt32) -> CALayer? { CALayer() }
    }

    func testTheGameFillsItsPartAndLearnsTheSize() {
        var sent: [HostMessage] = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = HostedGameView(showsPointer: true, hosting: PlainLayers(), notifications: NotificationCenter()) { sent.append($0) }
        window.contentView = view
        XCTAssertEqual(sent, [], "nobody draws yet")
        view.show(SharedLayer(contextID: 1, start: 0, width: 0.5))
        view.show(SharedLayer(contextID: 2, start: 0.5, width: 0.5))
        XCTAssertEqual(view.layer?.sublayers?.last?.frame, CGRect(x: 400, y: 0, width: 400, height: 600))
        view.setFrameSize(NSSize(width: 400, height: 300))
        XCTAssertEqual(view.layer?.sublayers?.last?.frame, CGRect(x: 200, y: 0, width: 200, height: 300))
        let widths = sent.compactMap { if case .view(let viewport) = $0 { viewport.width } else { nil } }
        XCTAssertEqual(widths, [800, 800, 400])
    }

    func testKeysAreLetGoWithTheKeyboard() throws {
        var sent: [HostMessage] = []
        let notifications = NotificationCenter()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = HostedGameView(showsPointer: true, hosting: PlainLayers(), notifications: notifications) { sent.append($0) }
        window.contentView = view
        let key = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
        ))
        view.keyDown(with: key)
        notifications.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(sent, [.input(HeldInput(keys: [6])), .input(HeldInput())])
    }

    func testAComputerHasTheWholeKeyboard() throws {
        func press(_ codes: [UInt16], on role: KeyboardRole) throws -> (sent: [HostMessage], own: Int) {
            var sent: [HostMessage] = [], own = 0
            let view = HostedGameView(
                showsPointer: false, keyboard: role, hosting: PlainLayers(), notifications: NotificationCenter()
            ) { sent.append($0) }
            view.onQuit = { own += 1 }
            view.onToggleControls = { own += 1 }
            view.onReleasePointer = { own += 1 }
            for code in codes {
                view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
                )))
            }
            view.flagsChanged(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 58
            )))
            return (sent, own)
        }
        let pad = try press([53, 48], on: .gamepad)
        XCTAssertEqual(pad.own, 3)
        XCTAssertEqual(pad.sent, [.input(HeldInput(keys: [58]))])
        let computer = try press([53, 48], on: .computer)
        XCTAssertEqual(computer.own, 0, "keys are held besides")
        XCTAssertEqual(computer.sent.last, .input(HeldInput(keys: [53, 48, 58])))
    }
}

@MainActor
final class ReleaseTapTests: XCTestCase {
    private struct NoLayers: LayerHosting {
        func layer(showing contextID: UInt32) -> CALayer? { nil }
    }

    private var releases = 0

    private func event(_ type: NSEvent.EventType, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        ))
    }

    func testATapOfControlAndOptionAloneReleasesAComputersPointer() throws {
        let view = HostedGameView(
            showsPointer: false, keyboard: .computer, hosting: NoLayers(), notifications: NotificationCenter()
        ) { _ in }
        view.onReleasePointer = { self.releases += 1 }
        view.flagsChanged(with: try event(.flagsChanged, 59, .control))
        view.flagsChanged(with: try event(.flagsChanged, 58, [.control, .option]))
        XCTAssertEqual(releases, 0, "a game may be about to get another key")
        view.flagsChanged(with: try event(.flagsChanged, 59, .option))
        view.flagsChanged(with: try event(.flagsChanged, 58))
        XCTAssertEqual(releases, 1)

        view.flagsChanged(with: try event(.flagsChanged, 59, .control))
        view.flagsChanged(with: try event(.flagsChanged, 58, [.control, .option]))
        view.keyDown(with: try event(.keyDown, 123, [.control, .option]))
        view.keyUp(with: try event(.keyUp, 123, [.control, .option]))
        view.flagsChanged(with: try event(.flagsChanged, 58, .control))
        XCTAssertEqual(releases, 1, "shooting sideways in Doom")
    }
}

@MainActor
final class SpeedMenuTests: XCTestCase {
    func testAComputersSpeedIsChosenOrStepped() throws {
        var sent: [HostMessage] = []
        var game = gameDescription()
        game.speed = .automatic
        let player = RemotePlayer(game) { sent.append($0) }
        let menu = SpeedMenu(player: player)
        func choose(_ title: String) throws {
            menu.refill()
            let item = try XCTUnwrap(menu.items.first { $0.title == title })
            NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        }
        try choose("Slower")
        try choose("Slower")
        try choose("Unlimited")
        XCTAssertEqual(sent, [.speed(.i486DX2), .speed(.i486), .speed(.unlimited)])
        menu.refill()
        menu.update()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Unlimited"])
        XCTAssertEqual(menu.items.first?.isEnabled, false, "nothing is faster")
    }
}

@MainActor
final class ControlsMenuTests: XCTestCase {
    private struct Codes: KeyNaming {
        func name(of key: KeyInput) -> String { String(key.code) }
    }

    private let pads = [1, 2].map { PlayerDevices.Gamepad(id: GamepadID(kind: "dualShock4", number: $0), name: "DS4") }

    private func menu(_ devices: PlayerDevices) -> (menu: ControlsMenu, player: RemotePlayer, sent: () -> [HostMessage]) {
        var sent: [HostMessage] = []
        let player = RemotePlayer(gameDescription()) { sent.append($0) }
        player.devices = devices
        let menu = ControlsMenu(player: player, keyNames: Codes())
        menu.refill()
        return (menu, player, { sent })
    }

    private func press(_ item: NSMenuItem?) {
        guard let item, let action = item.action else { return XCTFail("nothing to press") }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    func testEveryPlayerChoosesAmongEverything() {
        let (menu, player, sent) = menu(PlayerDevices(
            players: [.init(number: 1, gamepad: pads[0].id, usesKeyboard: true), .init(number: 2, choice: .gamepad(pads[1].id), gamepad: pads[1].id)],
            gamepads: pads
        ))
        XCTAssertEqual(menu.items.map(\.title), ["Player 1: DS4 1 + Keyboard", "Player 2: DS4 2"])
        let choices = menu.items[1].submenu?.items ?? []
        XCTAssertEqual(choices.map(\.title), ["Automatic", "Keyboard", "Keyboard and Mouse (Right Stick)", "Keyboard and Mouse (Left Stick)", "DS4 1", "DS4 2", "None", "", "Next Device"])
        XCTAssertEqual(choices.filter { $0.state == .on }.map(\.title), ["DS4 2"])
        press(choices[1])
        press(choices[2])
        press(choices[8])
        press(choices[0])
        XCTAssertEqual(sent(), [.assign(.keyboard, player: 2), .assign(.keyboardAndMouse(.right), player: 2), .assign(InputDevice.none, player: 2), .assign(nil, player: 2)])
        withExtendedLifetime(player) {}
    }

    func testPlayersWhoShareTheKeyboardAreToldTheirKeys() {
        let (menu, player, _) = menu(PlayerDevices(players: [
            .init(number: 1, choice: .keyboard, usesKeyboard: true, specialKeys: PlayerInputLayout.leftKeys.sources),
            .init(number: 2, choice: .keyboard, usesKeyboard: true, specialKeys: PlayerInputLayout.rightKeys.sources),
            .init(number: 3),
        ]))
        XCTAssertEqual(menu.items[0].submenu?.items.suffix(3).first?.title, "Move: 13  0  1  2")
        XCTAssertEqual(menu.items[2].submenu?.items.map(\.title), ["Automatic", "None", "", "Next Device"], "the keyboard has two sides")
        withExtendedLifetime(player) {}
    }

    func testTheFirstPlayerHasTheComputersKeyboard() {
        func shown(_ keyboard: ComputerKeyboard?) -> NSMenu {
            menu(PlayerDevices(
                players: [.init(number: 1, usesKeyboard: true), .init(number: 2)], keyboard: .computer, computerKeyboard: keyboard
            )).menu
        }
        let own = shown(.builtIn)
        XCTAssertEqual(own.items.prefix(2).map(\.title), ["Player 1: Built-in Keyboard", "Player 2: None"])
        XCTAssertEqual(own.items[0].submenu?.items.map(\.title), ["Automatic", "Built-in Keyboard", "", "Next Device"])
        XCTAssertEqual(own.items.last?.title, "Control + Option shows the controls and releases the pointer")
        XCTAssertEqual(shown(.external("Magic Keyboard")).items[0].title, "Player 1: Magic Keyboard")
        XCTAssertEqual(shown(nil).items[0].title, "Player 1: Keyboard")
    }

    func testThereIsOneMouse() {
        let devices = PlayerDevices(players: [.init(number: 1, choice: .keyboardAndMouse(.right), usesKeyboard: true), .init(number: 2)])
        XCTAssertEqual(devices.options(for: 2), [nil, .keyboard, InputDevice.none])
        XCTAssertTrue(devices.canAssign(.keyboardAndMouse(.left), to: 1))
        let guns = PlayerDevices(players: [.init(number: 1)], takesMouse: false)
        XCTAssertEqual(guns.options(for: 1), [nil, .keyboard, InputDevice.none])
    }
}

@MainActor
final class PlayerViewPointerTests: XCTestCase {
    private final class FakeLock: PointerLocking {
        private(set) var isLocked = false
        func lock(at point: CGPoint) { isLocked = true }
        func unlock() { isLocked = false }
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private struct NoLayers: LayerHosting {
        func layer(showing contextID: UInt32) -> CALayer? { nil }
    }

    private struct Codes: KeyNaming {
        func name(of key: KeyInput) -> String { String(key.code) }
    }

    private var sent: [HostMessage] = []
    private let lock = FakeLock()

    private func makeView() -> (view: PlayerView, game: HostedGameView, window: NSWindow) {
        let player = RemotePlayer(gameDescription()) { _ in }
        let game = HostedGameView(showsPointer: false, hosting: NoLayers(), notifications: NotificationCenter()) { self.sent.append($0) }
        let view = PlayerView(
            game: game, bar: ControlBar(player: player, keyNames: Codes()), followsMouse: true, pointerLock: lock,
            notifications: NotificationCenter()
        )
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (view, game, window)
    }

    func testThePointerIsPinnedOnlyWhileTheMousePlays() {
        let (view, _, window) = makeView()
        XCTAssertFalse(lock.isLocked)
        view.toggleControls()
        view.steersWithMouse = true
        XCTAssertTrue(lock.isLocked, "the bar goes, too")
        view.toggleControls()
        XCTAssertFalse(lock.isLocked)
        view.toggleControls()
        XCTAssertTrue(lock.isLocked)
        view.steersWithMouse = false
        XCTAssertFalse(lock.isLocked)
        withExtendedLifetime(window) {}
    }

    func testControlAndOptionReleaseThePointerUntilTheNextClick() throws {
        let (view, game, window) = makeView()
        view.steersWithMouse = true
        func flags(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 58
            ))
        }
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 400, y: 300), modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        game.flagsChanged(with: try flags(.option))
        XCTAssertTrue(lock.isLocked, "one of them is not enough")
        game.flagsChanged(with: try flags([.control, .option, .shift]))
        XCTAssertFalse(lock.isLocked)
        sent = []
        game.mouseMoved(with: click)
        game.mouseDown(with: click)
        XCTAssertTrue(lock.isLocked)
        XCTAssertEqual(sent, [], "neither turns nor shoots")
        game.mouseDown(with: click)
        XCTAssertEqual(sent.count, 1)
        withExtendedLifetime(window) {}
    }
}
