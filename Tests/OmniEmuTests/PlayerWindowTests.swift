import Clocks
import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

private struct PlainLayers: LayerHosting {
    func layer(showing contextID: UInt32) -> CALayer? { CALayer() }
}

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
    let states: SavedStateControlling = RemotePlayer(gameDescription()) { _ in }
    let controls: PlayerControlling = RemotePlayer(gameDescription()) { _ in }
    var macView: MacViewChoosing?
    var overlayHost: (any GameOverlayHostWindow)?
    var onOverlayHostChange: (() -> Void)?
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
            clock: StubDateClock { self.time }
        )
    }

    func testTheWindowOpensWithTheGameAndGoesWithIt() {
        let windows = makeWindows()
        windows.gameStarted(pid: 7, connection: connection)
        XCTAssertTrue(windows.hostsGame(ofProcess: 7))
        XCTAssertNil(windows.states(ofProcess: 7))
        XCTAssertTrue(made.isEmpty, "the core is still loading")
        connection.report?(.started(gameDescription()))
        let layer = PlayerReport.layer(SharedLayer(contextID: 3, start: 0, width: 1))
        connection.report?(layer)
        XCTAssertEqual(made.first?.window.isShown, true)
        XCTAssertEqual(made.first?.window.reports, [layer])
        XCTAssertTrue(windows.states(ofProcess: 7) === made.first?.window.states)
        XCTAssertNil(windows.states(ofProcess: 6))
        windows.gameEnded(pid: 6)
        XCTAssertEqual(made.first?.window.isShown, true, "another process")
        windows.gameEnded(pid: 7)
        XCTAssertEqual(made.first?.window.isShown, false)
        XCTAssertFalse(windows.hostsGame(ofProcess: 7))
    }

    func testAGameOnTheTVHasAWindowThatNothingElseKnowsOf() {
        let windows = makeWindows()
        windows.isOnTV = true
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        XCTAssertEqual(made.map(\.style), [.besideTV])
        XCTAssertFalse(windows.states(ofProcess: 7) === made[0].window.states, "the TV loads without the window's question")
        XCTAssertTrue(windows.controls(ofProcess: 7) === made[0].window.controls)
        made[0].window.isInFront = true
        XCTAssertNil(windows.frontGamePID, "the game is on the TV")
        windows.gameEnded(pid: 7)
        XCTAssertFalse(made[0].window.isShown)
    }

    func testTheTouchScreensWindowComesAndGoesWithTheChoice() throws {
        let desktop = DesktopServices.fake()
        let windows = desktop.makePlayerWindows(files: FakeFS(), clock: DateClockImpl())
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        windows.isOnTV = true
        windows.gameStarted(pid: 7, connection: connection)
        var game = gameDescription()
        game.screens = ScreenControl.doubleScreen.choice(kept: nil, onTV: true)
        connection.report?(.started(game))
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0 is PlayerWindow })
        XCTAssertFalse(window.isVisible, "both screens are on the TV")
        let controls = try XCTUnwrap(windows.controls(ofProcess: 7))
        controls.screens?.screens = .apart
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.delegate?.windowShouldClose?(window), false)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(controls.screens?.screens, .sideBySide, "the TV shows both again")
        XCTAssertFalse(connection.sent.contains(.quit), "the game goes on")
        XCTAssertEqual(connection.sent.filter { if case .screens = $0 { true } else { false } }, [.screens(.apart), .screens(.sideBySide)])
        windows.gameEnded(pid: 7)
    }

    func testTheTVMenuShowsTheSameOnTheMacAndRemembersIt() throws {
        let desktop = DesktopServices.fake()
        let windows = desktop.makePlayerWindows(files: FakeFS(), clock: DateClockImpl())
        let chooser = MacViewChooserImpl(games: windows, memory: DuplicateMemoryImpl(defaults: desktop.defaults))
        XCTAssertEqual(chooser.macViews, [.nothing, .duplicate])
        XCTAssertEqual(chooser.macView, .nothing)
        chooser.macView = .duplicate
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        func newWindow() throws -> NSWindow {
            try XCTUnwrap(NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0 is PlayerWindow })
        }
        windows.isOnTV = true
        windows.gameStarted(pid: 7, connection: connection)
        var game = gameDescription()
        game.screens = ScreenControl.doubleScreen.choice(kept: nil, onTV: true)
        connection.report?(.started(game))
        let window = try newWindow()
        XCTAssertTrue(window.isVisible, "chosen before the game")
        XCTAssertEqual(connection.sent.first, .duplicate(true))
        XCTAssertEqual(chooser.macViews, [.nothing, .duplicate, .touchScreen])

        chooser.macView = .touchScreen
        XCTAssertEqual(windows.controls(ofProcess: 7)?.screens?.screens, .apart)
        XCTAssertTrue(window.isVisible)
        chooser.macView = .duplicate
        XCTAssertEqual(windows.controls(ofProcess: 7)?.screens?.screens, .sideBySide)
        XCTAssertTrue(window.isVisible)

        XCTAssertEqual(window.delegate?.windowShouldClose?(window), false)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(chooser.macView, .nothing)
        windows.gameEnded(pid: 7)
        XCTAssertEqual(chooser.macView, .nothing, "nor for the next game")
    }

    func testAGameInAWindowOfItsOwnHasNothingForTheTVMenu() {
        let windows = DesktopServices.fake().makePlayerWindows(files: FakeFS(), clock: DateClockImpl())
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        XCTAssertNil(windows.macViewOfTVGame)
        windows.gameEnded(pid: 7)
    }

    func testTheTVMenuHasTheLibrarysItemsAndMarksWhatTheMacShows() {
        var game = gameDescription()
        game.screens = ScreenControl.doubleScreen.choice(kept: nil, onTV: true)
        let player = RemotePlayer(game) { _ in }, menu = TVMenu(macView: player)
        XCTAssertEqual(menu.items.prefix(2).map(\.action), [
            #selector(TVMenuActions.toggleTVLibrary(_:)), #selector(TVMenuActions.toggleTVPads(_:)),
        ])
        XCTAssertNil(menu.items[0].target, "whichever menu bar it is in, the app delegate answers")
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Nothing"])
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Touch Screen"))
        menu.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Touch Screen"])
        XCTAssertEqual(player.screens?.screens, .apart)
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
        var quits = 0
        windows.onQuitAsked = { quits += 1 }
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        let window = made[0].window
        window.onQuit?()
        window.onQuit?()
        XCTAssertEqual(connection.sent, [.quit])
        XCTAssertEqual(killed, [])
        XCTAssertEqual(quits, 2, "a frozen game must go on each time")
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
        player.load(.kept(SavedState(file: URL(fileURLWithPath: "/s/a b.state"), date: Date())))
        XCTAssertEqual(sent, [.paused(true), .volume(0.25), .filter(.crt), .loadState("a b.state"), .paused(false)])
        XCTAssertFalse(player.isPaused)
    }

    func testEveryMessageSurvivesThePipe() {
        let states = [SavedState(file: URL(fileURLWithPath: "/s/Ünï\n.state"), date: Date(timeIntervalSinceReferenceDate: 1.5))]
        let reports: [PlayerReport] = [
            .started(gameDescription(guns: true)), .layer(SharedLayer(contextID: 9, start: 0.5, width: 0.5)),
            .states(states, hasQuickState: true), .canUseStates(false), .timer(RunTimer(seconds: 12.5, isRunning: true)), .runHold(.film), .runHold(nil), .disc(2), .vibration(.gentle), .failed(title: "A", reason: "line\nbreak"),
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

    /// From a menu, whose end must not let the game go on meanwhile.
    func testLoadingWaitsForTheAnswerAndHoldsTheGame() throws {
        var sent: [HostMessage] = [], answers: [@MainActor (Bool) -> Void] = []
        let player = RemotePlayer(gameDescription()) { sent.append($0) }
        player.keep([kept], hasQuickState: false)
        player.onAskToLoad = { save, answer in
            XCTAssertEqual(save, .kept(self.kept))
            answers.append(answer)
        }
        let menu = StatesMenu(player: player)
        menu.refill()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.keyEquivalent == "1" })
        player.isHeld = true
        menu.performActionForItem(at: index)
        player.isHeld = false
        XCTAssertEqual(sent, [.held(true), .held(true), .held(true)])
        menu.performActionForItem(at: index)
        XCTAssertEqual(answers.count, 1, "asked once")
        answers[0](false)
        XCTAssertEqual(sent.suffix(1), [.held(false)])
        menu.performActionForItem(at: index)
        answers[1](true)
        XCTAssertEqual(sent.suffix(3), [.held(false), .loadState("a.state"), .paused(false)])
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

    func testAFrozenGameLearnsOnlyTheLastSize() {
        var sent: [HostMessage] = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = HostedGameView(showsPointer: true, hosting: PlainLayers(), notifications: NotificationCenter()) { sent.append($0) }
        window.contentView = view
        view.show(SharedLayer(contextID: 1, start: 0, width: 1))
        sent = []
        view.isFrozen = true
        view.setFrameSize(NSSize(width: 700, height: 500))
        view.setFrameSize(NSSize(width: 640, height: 480))
        XCTAssertEqual(sent, [])
        view.isFrozen = false
        let widths = sent.compactMap { if case .view(let viewport) = $0 { viewport.width } else { nil } }
        XCTAssertEqual(widths, [640])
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

final class FingerTrackerTests: XCTestCase {
    private let here = CGPoint(x: 1, y: 2), there = CGPoint(x: 3, y: 4)

    func testTheFirstFingerDrawsUntilItIsLifted() {
        var fingers = FingerTracker()
        XCTAssertEqual(fingers.began(1, at: here, time: 0), .touch(here))
        XCTAssertEqual(fingers.moved(1, to: there), .touch(there))
        XCTAssertNil(fingers.began(2, at: here, time: 1), "a palm")
        XCTAssertNil(fingers.moved(2, to: there))
        XCTAssertNil(fingers.ended(2))
        XCTAssertEqual(fingers.moved(1, to: here), .touch(here))
        XCTAssertEqual(fingers.ended(1), .touch(nil))
        XCTAssertFalse(fingers.isTouched)
        XCTAssertEqual(fingers.began(3, at: here, time: 2), .touch(here))
    }

    func testTwoFingersTogetherDrawNothing() {
        var fingers = FingerTracker()
        _ = fingers.began(1, at: here, time: 0)
        XCTAssertEqual(fingers.began(2, at: there, time: 0.1), .twoFingerTap)
        XCTAssertNil(fingers.moved(1, to: there))
        XCTAssertNil(fingers.ended(1))
        XCTAssertNil(fingers.ended(2))
        XCTAssertEqual(fingers.began(1, at: here, time: 1), .touch(here))
    }
}

@MainActor
final class TouchedGameViewTests: XCTestCase {
    private var sent: [HostMessage] = []

    private func makeView(takesTouch: Bool = true) -> HostedGameView {
        let view = HostedGameView(
            showsPointer: true, takesTouch: takesTouch, hosting: PlainLayers(), notifications: NotificationCenter()
        ) { self.sent.append($0) }
        view.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        return view
    }

    private var lastInput: HeldInput? {
        sent.lazy.reversed().compactMap { if case .input(let input) = $0 { input } else { nil } }.first
    }

    private func press(at time: TimeInterval) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: time, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    func testAFingerGoesToTheGameAndTheClicksMadeUpFromItDoNot() throws {
        let view = makeView()
        view.feel(.touch(CGPoint(x: 150, y: 75)), at: 10)
        XCTAssertEqual(lastInput?.finger, ScreenPoint(x: 0.5, y: -0.5))
        view.mouseDown(with: try press(at: 10))
        view.feel(.touch(nil), at: 11)
        view.mouseDown(with: try press(at: 11.2))
        XCTAssertEqual(lastInput, HeldInput(aimX: lastInput?.aimX ?? 0, aimY: lastInput?.aimY ?? 0), "nothing is held")
        view.mouseDown(with: try press(at: 20))
        XCTAssertEqual(lastInput?.mouseButtons, [0], "a real mouse later on")
    }

    func testTwoFingersBringTheControls() {
        let view = makeView()
        var toggles = 0
        view.onToggleControls = { toggles += 1 }
        view.feel(.touch(.zero), at: 1)
        view.feel(.twoFingerTap, at: 1)
        XCTAssertEqual(toggles, 1)
        XCTAssertNotNil(lastInput)
        XCTAssertNil(lastInput?.finger)
    }

    func testOnlyGamesWithATouchScreenReadFingers() {
        XCTAssertEqual(makeView().gestureRecognizers.map(\.allowedTouchTypes), [.direct])
        XCTAssertTrue(makeView(takesTouch: false).gestureRecognizers.isEmpty)
    }
}

@MainActor
final class ScreensMenuTests: XCTestCase {
    func testTheControllersOwnScreenIsChosen() throws {
        var sent: [HostMessage] = []
        var game = gameDescription()
        let plain = ScreensMenu(player: RemotePlayer(game) { _ in })
        plain.refill()
        XCTAssertTrue(plain.items.isEmpty, "a console with one screen")
        game.screens = ScreenControl.cemu.choice(kept: nil, onTV: false)
        let player = RemotePlayer(game) { sent.append($0) }
        let menu = ScreensMenu(player: player)
        menu.refill()
        let item = try XCTUnwrap(menu.items.first { $0.title == "GamePad" })
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertEqual(sent, [.screens(.gamePad)])
        menu.refill()
        menu.update()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["GamePad"])
        for control in ScreenControl.allCases {
            game.screens = control.choice(kept: nil, onTV: true)
            let player = RemotePlayer(game) { _ in }
            let menu = ScreensMenu(player: player)
            menu.refill()
            XCTAssertEqual(menu.items.count, control.offered(onTV: true).count)
            XCTAssertEqual(Set(menu.items.map(\.keyEquivalent)).count, menu.items.count, "a key each")
        }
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
final class PerformanceMenuTests: XCTestCase {
    private struct Codes: KeyNaming {
        func name(of key: KeyInput) -> String { String(key.code) }
    }

    private var sent: [HostMessage] = []

    private func menu(_ choice: PerformanceChoice) -> PerformanceMenu {
        var game = gameDescription()
        game.performance = choice
        player = RemotePlayer(game) { self.sent.append($0) }
        let menu = PerformanceMenu(player: player!)
        menu.refill()
        return menu
    }

    /// The menu does not keep it.
    private var player: RemotePlayer?

    func testAPresetIsChosenWhileTheGameRuns() throws {
        let menu = menu(PerformanceChoice(preset: .balanced, presets: PerformancePreset.allCases, effect: .atOnce))
        XCTAssertEqual(menu.items.map(\.title), ["Best Performance", "Balanced", "Best Quality"])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Balanced"])
        let item = try XCTUnwrap(menu.items.last)
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertEqual(sent, [.performance(.quality)])
        menu.refill()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Best Quality"])
        XCTAssertTrue(menu.items.allSatisfy { !$0.keyEquivalent.isEmpty })
    }

    func testTheMenuSaysWhenAChangeHasToWait() {
        let menu = menu(PerformanceChoice(preset: .quality, presets: [.balanced, .quality], effect: .atNextStart))
        XCTAssertEqual(menu.items.map(\.title), ["Changes the next time you start the game", "Balanced", "Best Quality"])
    }

    /// The PlayStation has the most buttons.
    func testTheWindowIsNeverNarrowerThanTheFullestControlBar() {
        var game = gameDescription()
        game.discs = [1, 2]
        game.disc = 1
        game.forwardsFilms = false
        game.performance = PerformanceChoice(preset: .balanced, presets: PerformancePreset.allCases, effect: .atOnce)
        let player = RemotePlayer(game) { _ in }
        let bar = ControlBar(
            player: player, keyNames: Codes(), timerDisplays: TimerDisplays(statusBar: FakeSwitch(), overlay: FakeSwitch())
        )
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 450), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 600, height: 450)
        PlayerWindowController.fit(window, to: bar)
        XCTAssertGreaterThan(window.contentMinSize.width, bar.fittingSize.width)
        XCTAssertLessThan(window.contentMinSize.width, 700)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, window.contentMinSize)
        PlayerWindowController.fit(window, to: NSView())
        XCTAssertGreaterThan(window.contentMinSize.width, bar.fittingSize.width, "never narrower than it was")
    }

    func testOnlyAGameWithPresetsHasTheMenu() {
        func titles(_ choice: PerformanceChoice?) -> [String] {
            var game = gameDescription()
            game.performance = choice
            let player = RemotePlayer(game) { _ in }
            let bar = PlayerMenuBar(
                player: player, keyNames: Codes(), timerDisplays: TimerDisplays(statusBar: FakeSwitch(), overlay: FakeSwitch()),
                notifications: NotificationCenter(), toggleFullScreen: nil, toggleControls: {}
            )
            return bar.menu.items.compactMap(\.submenu?.title)
        }
        XCTAssertFalse(titles(nil).contains("Performance"))
        XCTAssertTrue(titles(PerformanceChoice(preset: .balanced, presets: [.balanced, .quality], effect: .atOnce)).contains("Performance"))
    }
}

@MainActor
private final class FakeSwitch: DisplaySwitching {
    var isOn = false
    var isUsable = true
}

@MainActor
final class TimerMenuTests: XCTestCase {
    private var sent: [HostMessage] = []

    private func press(_ title: String, in menu: LiveMenu) throws {
        menu.refill()
        let item = try XCTUnwrap(menu.items.first { $0.title == title }, title)
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
    }

    func testTheTimerStartsStopsAndResets() throws {
        let player = RemotePlayer(gameDescription()) { self.sent.append($0) }
        let statusBar = FakeSwitch(), overlay = FakeSwitch()
        let menu = TimerMenu(player: player, displays: TimerDisplays(statusBar: statusBar, overlay: overlay))
        menu.refill()
        menu.update()
        XCTAssertEqual(menu.items.first { $0.title == "Reset Timer" }?.isEnabled, false)
        try press("Start Timer", in: menu)
        player.learn(RunTimer(seconds: 61, isRunning: true))
        try press("Stop Timer", in: menu)
        try press("Reset Timer", in: menu)
        XCTAssertEqual(sent, [.runTimer(true), .runTimer(false), .resetTimer])
        XCTAssertEqual(menu.items.first?.title, "1:01.00 (1)")
        try press("Show Status Bar", in: menu)
        XCTAssertTrue(statusBar.isOn)
        XCTAssertFalse(overlay.isOn)
        statusBar.isUsable = false
        menu.refill()
        menu.update()
        XCTAssertEqual(menu.items.first { $0.title == "Show Status Bar" }?.isEnabled, false, "in full screen")
        try press("Show Timer in Full Screen", in: menu)
        XCTAssertTrue(overlay.isOn)
        menu.refill()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Show Status Bar", "Show Timer in Full Screen", "While OmniEmu Is Paused"])
    }

    func testTheTimerWaitsForWhatIsTicked() throws {
        var game = gameDescription()
        game.runHolds = [.emulatorPause, .loading]
        let player = RemotePlayer(game) { self.sent.append($0) }
        let menu = TimerMenu(player: player, displays: TimerDisplays(statusBar: FakeSwitch(), overlay: FakeSwitch()))
        menu.refill()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["While OmniEmu Is Paused"])
        XCTAssertFalse(menu.items.contains { $0.title == "During Cutscenes" }, "this game does not tell")
        try press("While Loading", in: menu)
        XCTAssertEqual(sent, [.runHolds([.emulatorPause, .loading])])
        player.learn(.loading)
        XCTAssertEqual(player.currentRunHold, .loading)
        player.isPaused = true
        XCTAssertEqual(player.currentRunHold, .emulatorPause)
        player.learn(nil)
        try press("While OmniEmu Is Paused", in: menu)
        XCTAssertNil(player.currentRunHold, "the timer goes on")
    }

    func testFilmsAreForwardedOnlyWhereTheyAreNoticed() throws {
        var game = gameDescription()
        XCTAssertNil(FilmItem.item(for: RemotePlayer(game) { _ in }))
        game.forwardsFilms = false
        let player = RemotePlayer(game) { self.sent.append($0) }
        let menu = GameMenu(player: player, toggleFullScreen: nil, toggleControls: {})
        try press("Fast-Forward Cutscenes", in: menu)
        menu.refill()
        XCTAssertEqual(menu.items.first { $0.title == "Fast-Forward Cutscenes" }?.state, .on)
        try press("Fast-Forward Cutscenes", in: menu)
        XCTAssertEqual(sent, [.forwardFilms(true), .forwardFilms(false)])
    }

    func testTheStatusBarChangesDiscs() throws {
        var game = gameDescription()
        XCTAssertNil(StatusBar(player: RemotePlayer(game) { _ in }).subviews.first { $0 is NSButton && !$0.isHidden })
        game.discs = [1, 2, 4]
        game.disc = 1
        let player = RemotePlayer(game) { self.sent.append($0) }
        let bar = StatusBar(player: player)
        bar.frame = NSRect(x: 0, y: 0, width: 600, height: StatusBar.height)
        bar.layoutSubtreeIfNeeded()
        let button = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(button.title, "Disc 1")
        XCTAssertIdentical(bar.hitTest(NSPoint(x: button.frame.midX, y: button.frame.midY)), button)
        XCTAssertNil(bar.hitTest(NSPoint(x: 400, y: 10)), "clicks elsewhere are the game's")

        let menu = DiscMenu(player: player)
        try press("Disc 4", in: menu)
        try press("Next Disc", in: menu)
        player.learn(disc: 4)
        bar.showDisc()
        XCTAssertEqual(button.title, "Disc 4")
        try press("Next Disc", in: menu)
        XCTAssertEqual(sent, [.insertDisc(4), .insertDisc(2), .insertDisc(1)])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Disc 4"])
    }

    func testTheStatusBarStartsStopsAndResetsTheTimer() throws {
        let player = RemotePlayer(gameDescription()) { self.sent.append($0) }
        let bar = StatusBar(player: player)
        player.onTimerChange = { bar.show($0) }
        // Away from the origin, as clicks arrive in the outer view's terms.
        let outer = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 100))
        outer.addSubview(bar)
        bar.frame = NSRect(x: 50, y: 20, width: 600, height: StatusBar.height)
        outer.layoutSubtreeIfNeeded()
        let place = NSPoint(x: 591, y: 33)
        let button = try XCTUnwrap(bar.hitTest(place) as? NSButton)
        XCTAssertEqual(button.toolTip, "Start Timer")
        let reset = try XCTUnwrap(bar.hitTest(NSPoint(x: 625, y: 33)) as? NSButton)
        XCTAssertEqual(reset.toolTip, "Reset Timer")
        XCTAssertFalse(reset.isEnabled, "at zero")
        XCTAssertNil(bar.hitTest(NSPoint(x: 400, y: 33)), "clicks elsewhere are the game's")

        button.performClick(nil)
        player.learn(RunTimer(seconds: 3, isRunning: true))
        XCTAssertEqual(button.toolTip, "Stop Timer")
        button.performClick(nil)
        player.learn(RunTimer(seconds: 4))
        XCTAssertEqual(button.toolTip, "Start Timer")
        XCTAssertTrue(reset.isEnabled)
        reset.performClick(nil)
        player.learn(RunTimer(starts: 1))
        XCTAssertFalse(reset.isEnabled, "at zero again, whatever its starts")
        XCTAssertEqual(sent, [.runTimer(true), .runTimer(false), .resetTimer])
        bar.isHidden = true
        XCTAssertNil(bar.hitTest(place))
    }

    func testOnlyAGameOnSeveralDiscsSharesItsTimer() throws {
        func menu(_ game: PlayerDescription) -> (TimerMenu, RemotePlayer) {
            let player = RemotePlayer(game) { self.sent.append($0) }
            return (TimerMenu(player: player, displays: TimerDisplays(statusBar: FakeSwitch(), overlay: FakeSwitch())), player)
        }
        var game = gameDescription()
        let (single, onlyDisc) = menu(game)
        single.refill()
        XCTAssertFalse(single.items.contains { $0.title == "Share Timer Between Discs" })
        game.sharesTimer = true
        let (several, player) = menu(game)
        try press("Share Timer Between Discs", in: several)
        XCTAssertEqual(sent, [.shareTimer(false)])
        XCTAssertEqual(player.sharesTimer, false)
        withExtendedLifetime(onlyDisc) {}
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

    func testForceFeedbackIsOfferedWhereTheGameHasIt() throws {
        var game = gameDescription()
        game.forceFeedback = .off
        var sent: [HostMessage] = []
        let player = RemotePlayer(game) { sent.append($0) }
        let menu = ControlsMenu(player: player, keyNames: Codes())
        menu.refill()
        XCTAssertEqual(menu.items.suffix(5).map(\.title), ["Force Feedback", "Off", "Gentle", "Medium", "Strong"])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Off"])
        press(menu.items.first { $0.title == "Gentle" })
        menu.refill()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Gentle"])
        XCTAssertEqual(sent, [.forceFeedback(.gentle)])
        withExtendedLifetime(player) {}
    }

    func testVibrationIsOfferedOnceTheGameShakesPads() throws {
        var sent: [HostMessage] = []
        let player = RemotePlayer(gameDescription()) { sent.append($0) }
        let menu = ControlsMenu(player: player, keyNames: Codes()), tv = TVVibrationSetting()
        menu.refill()
        XCTAssertFalse(menu.items.contains { $0.title == "Vibration" })
        XCTAssertTrue(tv.settings(of: player).isEmpty)
        player.learn(vibration: .strong)
        XCTAssertEqual(sent, [], "the player knows")
        menu.refill()
        XCTAssertEqual(menu.items.suffix(5).map(\.title), ["Vibration", "Off", "Gentle", "Medium", "Strong"])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Strong"])
        press(menu.items.first { $0.title == "Off" })
        XCTAssertEqual(tv.settings(of: player).map(\.value), ["Off"])
        tv.settings(of: player).first?.choices.first { $0.token == "medium" }?.choose()
        XCTAssertEqual(sent, [.vibration(.off), .vibration(.medium)])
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
    private let statusBar = StatusBar(player: nil)
    private let timerOverlay = TimerOverlay()

    private func makeView(keepsGameSize: Bool = false) -> (view: PlayerView, game: HostedGameView, window: NSWindow) {
        let player = RemotePlayer(gameDescription()) { _ in }
        let game = HostedGameView(showsPointer: false, hosting: NoLayers(), notifications: NotificationCenter()) { self.sent.append($0) }
        let view = PlayerView(
            game: game,
            bar: ControlBar(
                player: player, keyNames: Codes(), timerDisplays: TimerDisplays(statusBar: FakeSwitch(), overlay: FakeSwitch())
            ),
            statusBar: statusBar, timerOverlay: timerOverlay, keepsGameSize: keepsGameSize, followsMouse: true, pointerLock: lock, notifications: NotificationCenter()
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

    func testTheStatusBarTakesRoomOnlyWhereNobodyAimsByTheScreen() {
        func gameFrames(keepsGameSize: Bool) -> [CGRect] {
            let (view, game, window) = makeView(keepsGameSize: keepsGameSize)
            defer { withExtendedLifetime(window) {} }
            return [false, true, false].map {
                view.showsStatusBar = $0
                view.layoutSubtreeIfNeeded()
                return game.frame
            }
        }
        let whole = CGRect(x: 0, y: 0, width: 800, height: 600)
        let above = CGRect(x: 0, y: StatusBar.height, width: 800, height: 600 - StatusBar.height)
        XCTAssertEqual(gameFrames(keepsGameSize: false), [whole, above, whole])
        XCTAssertEqual(gameFrames(keepsGameSize: true), [whole, whole, whole])
    }

    func testInFullScreenTheTimerLiesOverThePictureInsteadOfBelowIt() {
        let (view, game, window) = makeView()
        view.showsStatusBar = true
        view.showsTimerInFullScreen = true
        XCTAssertTrue(timerOverlay.isHidden, "in a window")
        XCTAssertFalse(statusBar.isHidden)
        view.isFullScreen = true
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(timerOverlay.isHidden)
        XCTAssertTrue(statusBar.isHidden)
        XCTAssertEqual(game.frame, view.bounds, "the picture keeps its size")
        XCTAssertTrue(view.bounds.contains(timerOverlay.frame))
        XCTAssertNil(timerOverlay.hitTest(NSPoint(x: timerOverlay.frame.midX, y: timerOverlay.frame.midY)), "shots pass")
        view.showsTimerInFullScreen = false
        XCTAssertTrue(timerOverlay.isHidden)
        XCTAssertTrue(statusBar.isHidden, "it belongs to the window")
        view.isFullScreen = false
        XCTAssertFalse(statusBar.isHidden)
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
