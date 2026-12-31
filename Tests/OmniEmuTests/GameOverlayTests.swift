import Clocks
import PlayerControl
import XCTest
@testable import OmniEmu

final class GameOverlayMenuTests: XCTestCase {
    func testStartsOnResume() {
        var menu = GameOverlayMenu(hasEmulatorMenu: true, canSave: true)
        XCTAssertEqual(menu.handle(.activate), .resume)
    }

    func testSelectionWrapsBothWays() {
        var menu = GameOverlayMenu(hasEmulatorMenu: true, canSave: true)
        XCTAssertNil(menu.handle(.up))
        XCTAssertEqual(menu.selection, .quit)
        XCTAssertNil(menu.handle(.down))
        XCTAssertEqual(menu.selection, .resume)
    }

    func testOffersOnlyWhatTheEmulatorCanDo() {
        XCTAssertEqual(GameOverlayMenu(hasEmulatorMenu: true, canSave: true).items, [.resume, .emulatorMenu, .saveAndLeave, .quit])
        XCTAssertEqual(GameOverlayMenu(hasEmulatorMenu: false, canSave: false).items, [.resume, .quit])
    }

    func testQuitNeedsTwoPresses() {
        var menu = GameOverlayMenu(hasEmulatorMenu: true, canSave: true)
        menu.select(.quit)
        XCTAssertNil(menu.handle(.activate))
        XCTAssertTrue(menu.isConfirming)
        XCTAssertEqual(menu.handle(.activate), .quit)
    }

    func testCancelBacksOutOfQuitThenResumes() {
        var menu = GameOverlayMenu(hasEmulatorMenu: true, canSave: true)
        menu.select(.quit)
        _ = menu.handle(.activate)
        XCTAssertNil(menu.handle(.cancel))
        XCTAssertFalse(menu.isConfirming)
        XCTAssertEqual(menu.handle(.cancel), .resume)
    }

    func testDirectActionsConfirmOnlyWhenTheyLoseProgress() {
        var menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: true, actions: [.saveState, .reset])
        XCTAssertEqual(menu.items, [.resume, .action(.saveState), .action(.reset), .saveAndLeave, .quit], "nothing to load")
        menu.select(.action(.saveState))
        XCTAssertEqual(menu.handle(.activate), .action(.saveState))
        menu.select(.action(.reset))
        XCTAssertNil(menu.handle(.activate))
        XCTAssertTrue(GameOverlayText.title(for: .action(.reset), in: menu, emulator: "X").hasPrefix("Press Again"))
        XCTAssertEqual(GameOverlayText.title(for: .quit, in: menu, emulator: "X"), "Quit Without Saving")
        XCTAssertEqual(menu.handle(.activate), .action(.reset))
    }

    private let kept = GameSave.kept(SavedState(file: URL(fileURLWithPath: "/s/a.state"), date: Date(timeIntervalSinceReferenceDate: 0)))

    private func statesMenu() -> GameOverlayMenu {
        var menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: true, actions: [.saveState, .reset], saves: [kept, .quick])
        XCTAssertEqual(menu.items, [.resume, .action(.saveState), .states, .action(.reset), .saveAndLeave, .quit])
        menu.select(.states)
        XCTAssertNil(menu.handle(.activate))
        return menu
    }

    func testAStateIsPickedAndThenConfirmed() {
        var menu = statesMenu()
        XCTAssertEqual(menu.items, [.action(.load(kept)), .action(.load(.quick)), .back])
        XCTAssertEqual(menu.selection, .action(.load(kept)))
        XCTAssertTrue(menu.canSave, "also on this page")
        XCTAssertNil(menu.handle(.activate))
        XCTAssertEqual(GameOverlayText.title(for: menu.selection, in: menu, emulator: "X"), "Press Again to Load")
        XCTAssertNil(menu.handle(.down))
        XCTAssertNil(menu.handle(.activate), "another state is another question")
        XCTAssertEqual(menu.handle(.activate), .action(.load(.quick)))
    }

    func testBackingOutOfTheStatesGoesStepByStep() {
        var menu = statesMenu()
        XCTAssertNil(menu.handle(.activate))
        XCTAssertNil(menu.handle(.cancel))
        XCTAssertFalse(menu.isConfirming)
        XCTAssertTrue(menu.showsStates)
        XCTAssertNil(menu.handle(.cancel))
        XCTAssertEqual(menu.selection, .states)
        XCTAssertNil(menu.handle(.activate))
        XCTAssertNil(menu.handle(.up))
        XCTAssertEqual(menu.selection, .back)
        XCTAssertNil(menu.handle(.activate))
        XCTAssertFalse(menu.showsStates)
        XCTAssertEqual(menu.handle(.cancel), .resume)
    }

    func testMovingAwayForgetsQuitConfirmation() {
        var menu = GameOverlayMenu(hasEmulatorMenu: true, canSave: true)
        menu.select(.quit)
        _ = menu.handle(.activate)
        _ = menu.handle(.up)
        _ = menu.handle(.down)
        XCTAssertNil(menu.handle(.activate))
    }
}

final class GameOverlayTextTests: XCTestCase {
    func testLeavingSaysWhatHappensToTheGame() {
        var menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: true)
        XCTAssertEqual(GameOverlayText.title(for: .saveAndLeave, in: menu, emulator: "X"), "Save, Quit & Back to OmniEmu")
        XCTAssertEqual(GameOverlayText.title(for: .quit, in: menu, emulator: "X"), "Quit Without Saving")
        menu.select(.saveAndLeave)
        XCTAssertTrue(GameOverlayText.detail(for: menu, emulator: "X").contains("quits the game"))

        menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: false)
        XCTAssertEqual(GameOverlayText.title(for: .quit, in: menu, emulator: "X"), "Quit & Back to OmniEmu")
        menu.select(.quit)
        XCTAssertTrue(GameOverlayText.detail(for: menu, emulator: "X").hasPrefix("X cannot save"))
    }

    func testPlayTime() {
        XCTAssertEqual(GameOverlayText.playTime(59), "Playing for less than a minute")
        XCTAssertEqual(GameOverlayText.playTime(60), "Playing for 1 min")
        XCTAssertEqual(GameOverlayText.playTime(3_720), "Playing for 1 hr 2 min")
    }
}

@MainActor
final class GameOverlayGamepadInputTests: XCTestCase {
    private final class FakePad: GamepadSource {
        var dpad: (x: Int, y: Int) = (0, 0)
        var presses: Set<Int> = []
        func start() {}
        func stop() {}
        func pollButtonPresses() -> Set<Int> {
            defer { presses = [] }
            return presses
        }
    }

    func testHeldInputIsIgnoredAndDpadFiresOncePerPress() {
        let pad = FakePad()
        pad.presses = [1]
        pad.dpad = (0, -1)
        let input = PollingGameOverlayGamepadInputImpl(source: pad)
        var commands: [GameOverlayCommand] = []
        input.onCommand = { commands.append($0) }
        input.start()
        defer { input.stop() }

        input.poll()
        XCTAssertEqual(commands, [])
        pad.dpad = (0, 0)
        input.poll()
        pad.dpad = (0, -1)
        input.poll()
        input.poll()
        XCTAssertEqual(commands, [.down])
        pad.presses = [1]
        input.poll()
        pad.presses = [2]
        input.poll()
        XCTAssertEqual(commands, [.down, .activate, .cancel])
    }
}

@MainActor
final class GameOverlayCoordinatorTests: XCTestCase {
    private static let gamePID: Int32 = 500
    private static let ownPID: Int32 = 100

    private final class Log { var events: [String] = [] }

    private final class FakeDisplay: GameOverlayDisplaying {
        var onCommand: ((GameOverlayCommand) -> Void)?
        var onChoose: ((GameOverlayMenu.Item) -> Void)?
        let log: Log
        init(log: Log) { self.log = log }
        func show(_ session: GameOverlaySession, menu: GameOverlayMenu) { log.events.append("show") }
        func update(_ menu: GameOverlayMenu) {}
        func showNotice(_ text: String) { log.events.append("notice") }
        var isInView = true
        func bringForward() {
            isInView = true
            log.events.append("forward")
        }
        func hide() { log.events.append("hide") }
    }

    private final class FakeHotKey: GlobalHotKey {
        var onPressed: (() -> Void)?
        var isRegistered = false
        func register() { isRegistered = true }
        func unregister() { isRegistered = false }
    }

    private final class FakeHome: HomeButtonMonitor {
        var onPressed: (() -> Void)?
        var isRunning = false
        func start() { isRunning = true }
        func stop() { isRunning = false }
    }

    private final class FakeGamepad: GameOverlayGamepadInput {
        var onCommand: ((GameOverlayCommand) -> Void)?
        var isRunning = false
        func start() { isRunning = true }
        func stop() { isRunning = false }
    }

    private final class FakeFrontmost: FrontmostAppObserver {
        var onChange: (() -> Void)?
        var frontmostPID: Int32? = GameOverlayCoordinatorTests.gamePID
        func start() {}
        func stop() {}
        func switchTo(_ pid: Int32) {
            frontmostPID = pid
            onChange?()
        }
    }

    private final class FakeProcess: GameProcessPausing {
        let log: Log
        init(log: Log) { self.log = log }
        func pause(pid: Int32) { log.events.append("pause \(pid)") }
        func resume(pid: Int32) { log.events.append("resume \(pid)") }
    }

    private final class FakeSuspension: GameSuspending {
        var isSupported = true
        var isStateFound = true
        let log: Log
        init(log: Log) { self.log = log }
        func canSuspend(_ game: GameDefinition) -> Bool { isSupported }
        func requestSuspend(_ game: GameDefinition, pid: Int32) { log.events.append("save \(pid)") }
        func cancelRequest(_ game: GameDefinition) { log.events.append("cancel save") }
        func gameEnded(_ game: GameDefinition, suspendRequestedAt requestedAt: Date?) -> Bool {
            log.events.append(requestedAt == nil ? "ended" : "ended after save")
            return requestedAt != nil && isStateFound
        }
    }

    private final class FakeControls: RunningGameControlling {
        let log: Log
        init(log: Log) { self.log = log }
        func actions(for game: GameDefinition, pid: Int32) -> [RunningGameAction] { [.saveState] }
        func saves(of game: GameDefinition, pid: Int32) -> [GameSave] { [.quick] }
        func perform(_ action: RunningGameAction, on game: GameDefinition, pid: Int32) { log.events.append("\(action) \(pid)") }
    }

    private final class FakeShortcuts: EmulatorMenuShortcutReading {
        var shortcut: EmulatorKeyStroke? = EmulatorKeyStroke(keyCode: 1)
        func hasMenu(emulatorID: String) -> Bool { true }
        func currentShortcut(emulatorID: String) -> EmulatorKeyStroke? { shortcut }
    }

    private final class FakeKeys: EmulatorKeySending {
        var isAllowed = true
        let log: Log
        init(log: Log) { self.log = log }
        func requestAccess() -> Bool { isAllowed }
        func send(_ stroke: EmulatorKeyStroke, to pid: Int32) { log.events.append("key \(stroke.keyCode) \(pid)") }
    }

    /// Holds scheduled work until the test lets the time pass.
    @MainActor
    private final class FakeClock {
        var pending: [@MainActor () -> Void] = []
        func run() {
            let work = pending
            pending = []
            for item in work { item() }
        }
    }

    private let clock = FakeClock()
    private let shortcuts = FakeShortcuts()
    private lazy var keys = FakeKeys(log: log)
    private lazy var suspension = FakeSuspension(log: log)
    private let log = Log()
    private let hotKey = FakeHotKey()
    private let home = FakeHome()
    private let gamepad = FakeGamepad()
    private let frontmost = FakeFrontmost()
    private lazy var display = FakeDisplay(log: log)
    private lazy var overlay = GameOverlayCoordinator(
        display: display,
        menuShortcuts: shortcuts,
        suspension: suspension,
        controls: FakeControls(log: log),
        hotKey: hotKey,
        homeButton: home,
        gamepad: gamepad,
        frontmostApp: frontmost,
        process: FakeProcess(log: log),
        keySender: keys,
        ownPID: Self.ownPID,
        schedule: { [clock] _, work in clock.pending.append(work) },
        clock: DateClockImpl(),
        quitGame: { [log] in log.events.append("quit") }
    )

    private func launch() {
        overlay.onPlaceNotSaved = { [log] _ in log.events.append("not saved") }
        frontmost.frontmostPID = Self.gamePID
        overlay.gameDidLaunch(.fixture(), pid: Self.gamePID)
    }

    /// Launches, opens the overlay and chooses to save and leave.
    private func save() {
        launch()
        hotKey.onPressed?()
        display.onChoose?(.saveAndLeave)
    }

    func testSavingThawsTheGameAndKeepsTheOverlayUntilItQuits() {
        save()
        XCTAssertEqual(log.events, ["show", "pause 500", "notice", "resume 500", "save 500"])
        XCTAssertTrue(overlay.isSaving)
        overlay.gameEnded()
        XCTAssertEqual(log.events.suffix(2), ["hide", "ended after save"])
        clock.run()
        XCTAssertEqual(log.events.last, "ended after save")
    }

    func testDirectActionThawsTheGameFirst() {
        launch()
        hotKey.onPressed?()
        log.events = []
        display.onChoose?(.action(.saveState))
        XCTAssertEqual(log.events, ["hide", "resume 500", "saveState 500"])
        XCTAssertFalse(overlay.isVisible)
    }

    func testAStateIsLoadedOnlyOnceConfirmed() {
        launch()
        hotKey.onPressed?()
        log.events = []
        display.onChoose?(.states)
        display.onChoose?(.action(.load(.quick)))
        XCTAssertEqual(log.events, [])
        XCTAssertTrue(overlay.isVisible)
        display.onChoose?(.action(.load(.quick)))
        XCTAssertEqual(log.events, ["hide", "resume 500", "load(PlayerControl.GameSave.quick) 500"])
    }

    func testInputDuringASaveIsIgnored() {
        save()
        log.events = []
        hotKey.onPressed?()
        home.onPressed?()
        display.onCommand?(.cancel)
        display.onChoose?(.quit)
        frontmost.switchTo(999)
        XCTAssertEqual(log.events, [])
        XCTAssertTrue(overlay.isSaving)
    }

    func testAMissingStateIsReported() {
        suspension.isStateFound = false
        save()
        overlay.gameEnded()
        XCTAssertEqual(log.events.last, "not saved")
    }

    func testAGameThatDoesNotQuitIsHandedBackWithoutASecondTry() {
        save()
        log.events = []
        clock.run()
        XCTAssertEqual(log.events, ["cancel save", "hide", "show", "pause 500", "notice"])
        XCTAssertFalse(overlay.isSaving)
        display.onChoose?(.saveAndLeave)
        XCTAssertFalse(log.events.contains("save 500"))
        // It may still save late; the state must not be missed.
        overlay.gameEnded()
        XCTAssertEqual(log.events.last, "ended after save")
    }

    func testQuittingOmniEmuDuringASaveLeavesTheGameToFinish() {
        save()
        log.events = []
        overlay.shutdown()
        XCTAssertEqual(log.events, [])
    }

    func testEmulatorMenuSendsTheShortcutAsBoundNow() {
        launch()
        hotKey.onPressed?()
        shortcuts.shortcut = EmulatorKeyStroke(keyCode: 42)
        display.onChoose?(.emulatorMenu)
        XCTAssertEqual(log.events.last, "resume 500")
        clock.run()
        XCTAssertEqual(log.events.last, "key 42 500")
    }

    func testEmulatorMenuExplainsWhatIsMissing() {
        launch()
        hotKey.onPressed?()
        keys.isAllowed = false
        display.onChoose?(.emulatorMenu)
        keys.isAllowed = true
        shortcuts.shortcut = nil
        display.onChoose?(.emulatorMenu)
        XCTAssertEqual(log.events, ["show", "pause 500", "notice", "notice"])
        XCTAssertTrue(overlay.isVisible)
    }

    func testHotKeyPausesThenResumes() {
        launch()
        hotKey.onPressed?()
        XCTAssertTrue(gamepad.isRunning)
        hotKey.onPressed?()
        XCTAssertFalse(gamepad.isRunning)
        XCTAssertEqual(log.events, ["show", "pause 500", "hide", "resume 500"])
    }

    func testAMinimisedOverlayComesBackInsteadOfLettingTheGameGoOn() {
        launch()
        hotKey.onPressed?()
        display.isInView = false
        log.events = []
        gamepad.onCommand?(.cancel)
        XCTAssertTrue(overlay.isVisible, "nobody sees what the pad does")
        home.onPressed?()
        XCTAssertEqual(log.events, ["forward"])
        home.onPressed?()
        XCTAssertEqual(log.events, ["forward", "hide", "resume 500"])
    }

    /// The window's close button is in reach beside the overlay.
    func testAFrozenGameGoesOnToQuitFromItsWindow() {
        launch()
        overlay.gameWillQuit()
        XCTAssertEqual(log.events, [])
        hotKey.onPressed?()
        log.events = []
        overlay.gameWillQuit()
        XCTAssertEqual(log.events, ["hide", "resume 500"])
    }

    func testQuittingFromTheWindowLeavesASaveAlone() {
        save()
        log.events = []
        overlay.gameWillQuit()
        XCTAssertEqual(log.events, [])
        XCTAssertTrue(overlay.isSaving)
    }

    func testHomeButtonToggles() {
        launch()
        home.onPressed?()
        XCTAssertTrue(overlay.isVisible)
        home.onPressed?()
        XCTAssertFalse(overlay.isVisible)
    }

    func testHotKeyIsHeldOnlyWhileGameIsFrontmost() {
        launch()
        XCTAssertTrue(hotKey.isRegistered)
        frontmost.switchTo(Self.ownPID)
        XCTAssertFalse(hotKey.isRegistered)
        frontmost.switchTo(Self.gamePID)
        XCTAssertTrue(hotKey.isRegistered)
    }

    func testHomeButtonWorksFromOmniEmuButNotFromOtherApps() {
        launch()
        frontmost.switchTo(999)
        home.onPressed?()
        XCTAssertFalse(overlay.isVisible)
        frontmost.switchTo(Self.ownPID)
        home.onPressed?()
        XCTAssertTrue(overlay.isVisible)
    }

    func testSwitchingAppsClosesAndResumes() {
        launch()
        hotKey.onPressed?()
        frontmost.switchTo(999)
        XCTAssertFalse(overlay.isVisible)
        XCTAssertEqual(log.events.last, "resume 500")
    }

    func testQuitResumesBeforeTerminating() {
        launch()
        hotKey.onPressed?()
        display.onChoose?(.quit)
        XCTAssertTrue(overlay.isVisible)
        display.onChoose?(.quit)
        XCTAssertEqual(log.events, ["show", "pause 500", "hide", "resume 500", "quit"])
    }

    func testGameExitClosesWithoutSignallingTheDeadProcess() {
        launch()
        hotKey.onPressed?()
        overlay.gameEnded()
        XCTAssertEqual(log.events, ["show", "pause 500", "hide", "ended"])
        XCTAssertFalse(hotKey.isRegistered)
        XCTAssertFalse(home.isRunning)
    }

    func testShutdownThawsAFrozenGame() {
        launch()
        hotKey.onPressed?()
        overlay.shutdown()
        XCTAssertEqual(log.events.last, "resume 500")
    }

    func testNothingOpensWithoutAGame() {
        _ = overlay
        hotKey.onPressed?()
        home.onPressed?()
        XCTAssertEqual(log.events, [])
    }
}

/// Real signals against a real child: freezing must not look like an exit
/// to the launcher, and a thawed game must still quit.
@MainActor
final class GameProcessPausingTests: XCTestCase {
    func testPausedChildStaysRunningAndQuitsAfterResume() async throws {
        let launcher = ProcessLauncherImpl()
        let exited = expectation(description: "exited")
        var hasExited = false
        XCTAssertTrue(launcher.launch(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["30"],
            label: "sleep",
            onTermination: { hasExited = true; exited.fulfill() },
            onFailure: { _ in }
        ))
        let pid = try XCTUnwrap(launcher.launchedPID)
        let process = SignalGameProcessPausingImpl()

        process.pause(pid: pid)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(launcher.isRunning)
        XCTAssertFalse(hasExited)

        process.resume(pid: pid)
        launcher.terminate()
        await fulfillment(of: [exited], timeout: 5)
    }
}

final class HomeButtonDecodingTests: XCTestCase {
    private func isPressed(_ id: UInt8, length: Int, byte: Int, value: UInt8, _ encoding: HomeButtonEncoding) -> Bool? {
        var report = [UInt8](repeating: 0, count: length)
        report[0] = id
        report[byte] = value
        return SonyHomeButtonReport.isPressed(in: report, encoding: encoding)
    }

    /// Layout captured from a DualSense over Bluetooth.
    func testDualSenseBluetoothReport() {
        XCTAssertEqual(isPressed(0x31, length: 78, byte: 11, value: 1, .dualSenseReport), true)
        XCTAssertEqual(isPressed(0x31, length: 78, byte: 9, value: 0x28, .dualSenseReport), false)
        // Touchpad click and mute share the byte.
        XCTAssertEqual(isPressed(0x31, length: 78, byte: 11, value: 0x06, .dualSenseReport), false)
    }

    func testOtherSonyReports() {
        XCTAssertEqual(isPressed(0x01, length: 64, byte: 10, value: 1, .dualSenseReport), true)
        XCTAssertEqual(isPressed(0x01, length: 10, byte: 7, value: 1, .dualSenseReport), true)
        XCTAssertEqual(isPressed(0x01, length: 64, byte: 7, value: 1, .dualShock4Report), true)
        XCTAssertEqual(isPressed(0x11, length: 78, byte: 9, value: 1, .dualShock4Report), true)
    }

    func testUnknownAndTruncatedReportsAreIgnored() {
        XCTAssertNil(isPressed(0x05, length: 64, byte: 10, value: 1, .dualSenseReport))
        XCTAssertNil(isPressed(0x31, length: 5, byte: 1, value: 1, .dualSenseReport))
    }

    func testVirtualGunPadsAreNotXboxPads() {
        XCTAssertNil(HomeButtonEncoding.of(vendorID: 0x045E, productID: 0x028E))
        XCTAssertEqual(HomeButtonEncoding.of(vendorID: 0x045E, productID: 0x0B13), .element)
        XCTAssertEqual(HomeButtonEncoding.of(vendorID: 0x054C, productID: 0x0CE6), .dualSenseReport)
        XCTAssertNil(HomeButtonEncoding.of(vendorID: 0x1234, productID: 1))
    }
}

@MainActor
final class CombinedHomeButtonMonitorTests: XCTestCase {
    private final class FakeMonitor: HomeButtonMonitor {
        var onPressed: (() -> Void)?
        func start() {}
        func stop() {}
    }

    func testOnePressSeenTwiceCountsOnce() {
        let hid = FakeMonitor()
        let framework = FakeMonitor()
        var now: TimeInterval = 10
        let combined = CombinedHomeButtonMonitorImpl(monitors: [hid, framework], clock: StubUptimeClock { now })
        var presses = 0
        combined.onPressed = { presses += 1 }

        hid.onPressed?()
        now += 0.05
        framework.onPressed?()
        XCTAssertEqual(presses, 1)
        now += 0.5
        hid.onPressed?()
        XCTAssertEqual(presses, 2)
    }
}

final class EmulatorMenuShortcutTests: XCTestCase {
    private static let support = "/home/Library/Application Support"
    private let fs = FakeFS()
    private lazy var reader = EmulatorMenuShortcutReaderImpl(
        executables: Dictionary(uniqueKeysWithValues: EmulatorProviderFactory.knownBackends.map {
            ($0.id, URL(fileURLWithPath: "/emu/\($0.id)"))
        }),
        support: URL(fileURLWithPath: Self.support, isDirectory: true),
        fileSystem: fs
    )

    private let escape = EmulatorKeyStroke(keyCode: 53)
    private let tab = EmulatorKeyStroke(keyCode: 48)
    private let f1 = EmulatorKeyStroke(keyCode: 122)

    func testBuiltInShortcutsWithoutSettings() {
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.duckStation), escape)
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.pcsx2), escape)
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.retroArch), f1)
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.mame), tab)
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.rpcs3),
                       EmulatorKeyStroke(keyCode: 109, modifiers: [.shift]))
        XCTAssertFalse(reader.hasMenu(emulatorID: BackendID.dosboxStaging))
        XCTAssertFalse(reader.hasMenu(emulatorID: BackendID.dolphin))
    }

    func testRebindingIsSeenOnTheNextRead() {
        let path = Self.support + "/DuckStation/settings.ini"
        fs.write(path, "[Hotkeys]\nOpenPauseMenu = Keyboard/Escape\n")
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.duckStation), escape)
        fs.write(path, "[Hotkeys]\nOpenPauseMenu = SDL-0/Guide\nOpenPauseMenu = Keyboard/Shift & Keyboard/F1\n")
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.duckStation),
                       EmulatorKeyStroke(keyCode: 122, modifiers: [.shift]))
        fs.write(path, "[Hotkeys]\nTogglePause = Keyboard/Space\n")
        XCTAssertNil(reader.currentShortcut(emulatorID: BackendID.duckStation))
    }

    func testRetroArch() {
        let path = Self.support + "/RetroArch/config/retroarch.cfg"
        fs.write(path, "input_menu_toggle_btn = \"5\"\ninput_menu_toggle = \"tab\"\n")
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.retroArch), tab)
        fs.write(path, "input_menu_toggle = \"nul\"\n")
        XCTAssertNil(reader.currentShortcut(emulatorID: BackendID.retroArch))
    }

    func testRPCS3UsesQtModifierNames() {
        let path = Self.support + "/rpcs3/GuiConfigs/CurrentSettings.ini"
        fs.write(path, "[Shortcuts]\ngw_home_menu=Ctrl+F1\n")
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.rpcs3),
                       EmulatorKeyStroke(keyCode: 122, modifiers: [.command]))
        fs.write(path, "[Meta]\nx=1\n")
        XCTAssertNotNil(reader.currentShortcut(emulatorID: BackendID.rpcs3))
    }

    func testMAMEFollowsItsConfiguredFolder() {
        func config(_ sequence: String) -> String {
            """
            <?xml version="1.0"?><mameconfig version="10"><system name="default"><input>
            <port type="UI_MENU"><newseq type="standard"> \(sequence) </newseq></port>
            </input></system></mameconfig>
            """
        }
        fs.write("/emu/cfg/default.cfg", config("JOYCODE_1_START OR KEYCODE_F1 NOT KEYCODE_LALT"))
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.mame), f1)
        fs.write("/emu/mame.ini", "cfg_directory             settings\n")
        XCTAssertEqual(reader.currentShortcut(emulatorID: BackendID.mame), tab)
        fs.write("/emu/settings/default.cfg", config("NONE"))
        XCTAssertNil(reader.currentShortcut(emulatorID: BackendID.mame))
    }
}
