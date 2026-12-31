import Clocks
import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
final class TVPadsTests: XCTestCase {
    private final class FakePlayer: PlayerTelling {
        var told: [String] = []
        func tell(_ message: HostMessage, toProcess pid: Int32) {
            if case .takesPads(let takes) = message { told.append("\(pid) \(takes)") }
        }
    }

    private final class FakeSource: GamepadSource {
        var dpad: (x: Int, y: Int) = (0, 0)
        var presses: Set<Int> = []
        var isRunning = false
        func start() { isRunning = true }
        func stop() { isRunning = false }
        func pollButtonPresses() -> Set<Int> {
            defer { presses = [] }
            return presses
        }
    }

    private final class FakeHome: HomeButtonMonitor {
        var onPressed: (() -> Void)?
        var isRunning = false
        func start() { isRunning = true }
        func stop() { isRunning = false }
    }

    private let player = FakePlayer()
    private let source = FakeSource()
    private let home = FakeHome()
    private lazy var lent = TVLentPadsImpl(sleep: { [unowned self] _ in await sleep(.seconds(2)) })
    private var now: TimeInterval = 100
    private var pauses = 0
    private var onPause: (Int) -> Void = { _ in }
    private var leaving: [CheckedContinuation<Void, Never>] = []
    private lazy var route = PadRouteImpl(player: player)
    private lazy var pads = TVPadsImpl(
        route: route, source: source, homeButton: home, lending: lent, clock: StubUptimeClock { [unowned self] in now },
        sleep: { [unowned self] in await sleep($0) }
    )

    /// Short pauses pass at once; the wait for a TV that left, when told to.
    private func sleep(_ duration: Duration) async {
        guard duration < .seconds(1) else { return await withCheckedContinuation { leaving.append($0) } }
        now += 0.008
        pauses += 1
        onPause(pauses)
    }

    private func ask(_ line: String, key: String = "a") async throws -> [[String]]? {
        let request = try XCTUnwrap(TVRequest(head: Data("\(line) HTTP/1.1\r\n\r\n".utf8), sender: ""))
        return await pads.answer(request, from: key)
    }

    private func waitUntilGone() async {
        for _ in 0 ..< 20 { await Task.yield() }
        let all = leaving
        leaving = []
        all.forEach { $0.resume() }
        for _ in 0 ..< 20 { await Task.yield() }
    }

    override func tearDown() async throws { await waitUntilGone() }

    func testTheTVAppGetsThePadsWhenItOpensAndGivesThemBack() async throws {
        XCTAssertEqual(route.place, .mac)
        source.presses = [1]
        let first = try await ask("GET /pads")
        XCTAssertEqual(first, [["pads", "tv"]], "what was pressed before is not for the TV")
        XCTAssertTrue(source.isRunning && home.isRunning)
        await waitUntilGone()
        XCTAssertEqual(route.place, .mac)
        XCTAssertFalse(route.isTVThere)
        XCTAssertFalse(source.isRunning || home.isRunning)
    }

    func testATVThatAsksAgainStays() async throws {
        _ = try await ask("GET /pads")
        for _ in 0 ..< 20 { await Task.yield() }
        // The wait after the first question ends during the second one.
        onPause = { [unowned self] in
            guard $0 == 1 else { return }
            leaving.forEach { $0.resume() }
            leaving = []
        }
        _ = try await ask("GET /pads?place=tv")
        XCTAssertTrue(route.isTVThere)
        XCTAssertEqual(route.place, .tv)
    }

    func testAnAnswerWaitsForAPress() async throws {
        _ = try await ask("GET /pads")
        onPause = { [unowned self] pause in
            if pause == 5 { source.presses = [1, 4] }
        }
        let pressed = try await ask("GET /pads?place=tv")
        XCTAssertEqual(pressed, [["pads", "tv"], ["press", "ok"]])
        XCTAssertEqual(pauses, 5)
        home.onPressed?()
        let menu = try await ask("GET /pads?place=tv")
        XCTAssertEqual(menu?.last, ["press", "menu"])
        let start = now
        let nothing = try await ask("GET /pads?place=tv")
        XCTAssertEqual(nothing, [["pads", "tv"]])
        XCTAssertEqual(now - start, TVPadsImpl.longestWait, accuracy: 0.02)
    }

    /// The very digits `TVApp/src/pad.c` and the Android app's `Pad.kt` write.
    private let gameCubeA = "02030801ff7f018000000000ff00"

    func testTheTVLendsItsPadsWhileAScreenSetsControls() async throws {
        _ = try await ask("GET /pads?lends=0")
        let refused = try await ask("POST /pads/held?state=\(gameCubeA)")
        XCTAssertEqual(refused, [])
        XCTAssertTrue(lent.pads.isEmpty, "nobody wants to know")

        let monitor = TVPadPressMonitorImpl(tv: lent), observer = TVPadConnectionObserverImpl(tv: lent)
        var states: [PadState] = [], comings = 0
        monitor.onChange = { states.append($0) }
        observer.onChange = { comings += 1 }
        observer.start()
        monitor.start()
        let wanted = try await ask("GET /pads?place=tv&lends=0")
        XCTAssertEqual(wanted, [["pads", "tv"], ["lend"]])
        XCTAssertEqual(pauses, 0, "at once")
        let old = try await ask("GET /pads?place=tv")
        XCTAssertEqual(old, [["pads", "tv"]], "an older app knows nothing of it")
        XCTAssertGreaterThan(pauses, 100, "and must not ask without a pause")

        let taken = try await ask("POST /pads/held?state=\(gameCubeA),nonsense")
        XCTAssertEqual(taken, [["lend"]])
        _ = try await ask("POST /pads/held?state=\(gameCubeA)")
        XCTAssertEqual(states, [PadState(pressed: [.gameCube: [.south, .start, .leftStickRight, .leftStickDown, .leftTrigger]])])
        XCTAssertEqual(comings, 1)
        await waitUntilGone()
        XCTAssertTrue(lent.pads.isEmpty)
        XCTAssertEqual(states.last, PadState())
        XCTAssertEqual(comings, 2)

        monitor.stop()
        XCTAssertTrue(lent.isWanted)
        observer.stop()
        let over = try await ask("GET /pads?place=tv&lends=1")
        XCTAssertEqual(over, [["pads", "tv"]])
    }

    func testAHeldDirectionRepeats() {
        var steps = TVPadSteps()
        XCTAssertEqual(steps.step((0, 1), at: 0), .up)
        XCTAssertNil(steps.step((0, 1), at: 0.3))
        XCTAssertEqual(steps.step((0, 1), at: 0.45), .up)
        XCTAssertNil(steps.step((0, 1), at: 0.5))
        XCTAssertEqual(steps.step((0, 1), at: 0.6), .up)
        XCTAssertEqual(steps.step((-1, 0), at: 0.61), .left)
        XCTAssertNil(steps.step((0, 0), at: 0.62))
        XCTAssertEqual(steps.step((0, -1), at: 0.63), .down)
    }

    func testTheUserMovesThePads() async throws {
        _ = try await ask("GET /pads")
        let moved = try await ask("POST /pads/mac")
        XCTAssertEqual(moved, [["pads", "mac"]])
        XCTAssertFalse(source.isRunning)
        let told = try await ask("GET /pads?place=tv")
        XCTAssertEqual(told, [["pads", "mac"]])
        route.move(to: .tv)
        let back = try await ask("GET /pads?place=mac")
        XCTAssertEqual(back, [["pads", "tv"]])
        let unknown = try await ask("POST /pads/moon")
        XCTAssertNil(unknown)
        route.move(to: .mac)
        await waitUntilGone()
        _ = try await ask("GET /pads")
        XCTAssertEqual(route.place, .tv, "a choice ends with the TV app")
    }

    func testTheTVOpenedLastHasThePads() async throws {
        _ = try await ask("GET /pads", key: "a")
        let second = try await ask("GET /pads", key: "b")
        XCTAssertEqual(second, [["pads", "tv"]])
        let first = try await ask("GET /pads?place=tv", key: "a")
        XCTAssertEqual(first, [["pads", "mac"]])
        _ = try await ask("POST /pads/tv", key: "a")
        let again = try await ask("GET /pads", key: "a")
        XCTAssertEqual(again, [["pads", "tv"]])
    }

    func testAGameTakesPadsOnlyWhereTheyPlay() {
        route.gameStarted(pid: 7, at: .tv)
        XCTAssertEqual(route.place, .tv, "also for a TV app that does not ask for pads")
        XCTAssertEqual(player.told, [])
        route.move(to: .mac)
        route.move(to: .tv)
        XCTAssertEqual(player.told, ["7 false", "7 true"])
        route.gameEnded(at: .tv)
        XCTAssertEqual(route.place, .mac)
    }

    func testAGameOnTheMacKeepsThePads() {
        route.gameStarted(pid: 8, at: .mac)
        route.isTVAppThere = true
        XCTAssertEqual(route.place, .mac)
        route.move(to: .tv)
        XCTAssertEqual(player.told, ["8 false"])
        route.isTVAppThere = false
        XCTAssertEqual(player.told, ["8 false", "8 true"])
        route.isTVAppThere = true
        route.gameEnded(at: .mac)
        XCTAssertEqual(route.place, .tv)
    }

    func testTheHomeButtonReachesWhoeverWantsIt() {
        let shared = SharedHomeButton(monitor: home)
        var isOnTV = false
        var heard: [String] = []
        let mac = shared.monitor { !isOnTV }, tv = shared.monitor { isOnTV }
        mac.onPressed = { heard.append("mac") }
        tv.onPressed = { heard.append("tv") }
        mac.start()
        tv.start()
        home.onPressed?()
        isOnTV = true
        home.onPressed?()
        XCTAssertEqual(heard, ["mac", "tv"])
        mac.stop()
        XCTAssertTrue(home.isRunning)
        tv.stop()
        XCTAssertFalse(home.isRunning)
    }

    func testPadsThatPlayElsewhereAreAtRest() {
        var isWanted = false
        let routed = RoutedGamepadSource(source) { isWanted }
        source.dpad = (1, 0)
        source.presses = [1]
        XCTAssertEqual(routed.dpad.x, 0)
        XCTAssertEqual(routed.pollButtonPresses(), [])
        isWanted = true
        XCTAssertEqual(routed.dpad.x, 1)
        XCTAssertEqual(routed.pollButtonPresses(), [], "an old press does not come later")
    }
}
