import HIDAccess
import PlayerControl
import XCTest
@testable import OmniEmu

/// GameCube controllers set like any other pad.
@MainActor
final class GameCubePadTests: XCTestCase {
    private struct Adapters: HIDDeviceListing {
        let count: Int
        func devices(matching matches: [HIDDeviceMatch]) -> [HIDDeviceInfo] {
            matches == GameCubeAdapter.matches
                ? (0 ..< count).map { _ in HIDDeviceInfo(vendorID: GameCubeAdapter.vendorID, productID: GameCubeAdapter.productID) } : []
        }
    }

    private struct Finder: PadFinder {
        var pads: [ConnectedPad] = []
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    private let store = PadLayoutStore(
        paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
    )

    private func device() -> FakeHIDDevice {
        FakeHIDDevice(HIDDeviceInfo(vendorID: GameCubeAdapter.vendorID, productID: GameCubeAdapter.productID))
    }

    /// The first socket's status, buttons and six axes.
    private func report(_ socket: [UInt8]) -> [UInt8] { [0x21] + socket + [UInt8](repeating: 0, count: 27) }

    private func layout(console: String) throws -> PlayerInputLayout {
        store.setPad(ConnectedPad(family: .gameCube).reference, forPlayer: 1)
        let emulator = try XCTUnwrap(PadEmulator.emulator(id: BackendID.libretro, consoleKey: console))
        let players = PadLaunchLayoutsImpl(store: store, finder: Finder())
            .players(for: TestPads.game(emulator: BackendID.libretro, console: console), emulator: emulator, executable: "")
        XCTAssertEqual(players.map(\.player), [1], "it may be connected to the TV")
        return try XCTUnwrap(LibretroPadLayouts.arguments(for: players).last.flatMap { PlayerInputLayout($0) })
    }

    func testEveryButtonOfAnAdapterIsHeard() async throws {
        let device = device(), access = FakeHIDAccess([device]), monitor = GameCubePressMonitorImpl(access: access)
        var states: [PadState] = []
        monitor.onChange = { states.append($0) }
        monitor.start()
        for _ in 0 ..< 200 where device.told.reports.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(device.told.reports, [[0x13]])
        let rest: [UInt8] = [128, 128, 128, 128, 30, 30]
        device.report(report([0x10, 0, 0] + rest))
        let expected: [PadControl] = [
            .south, .west, .east, .north, .dpadLeft, .dpadRight, .dpadDown, .dpadUp, .start, .rightShoulder, .rightTrigger, .leftTrigger,
        ]
        for (bit, control) in expected.enumerated() {
            let held = 1 << bit
            device.report(report([0x10, UInt8(held & 0xFF), UInt8(held >> 8)] + rest))
            XCTAssertEqual(states.last, PadState(pressed: [.gameCube: [control]]))
        }
        device.report(report([0x10, 0, 0, 128, 128, 128, 230, 200, 30]))
        XCTAssertEqual(states.last, PadState(pressed: [.gameCube: [.rightStickUp, .leftTrigger]]))
        access.unplug(device)
        XCTAssertEqual(states.last, PadState())
        monitor.stop()
        XCTAssertFalse(device.isOpen || access.isRunning)
    }

    func testWithoutChangesAGameCubeGameIsPlayedAsOnTheConsole() throws {
        let layout = try layout(console: "gamecube")
        XCTAssertEqual(layout.device, .gamepad(kind: GamepadID.gameCubeKind))
        let targets = LibretroPadLayouts.targets(forControllerKey: "gamecube")
        // As the player names what is on the pad: by its letters.
        for (input, source) in ["button_a": 8, "button_b": 0, "button_x": 9, "button_y": 1, "button_z": 11, "button_start": 3] {
            for target in try XCTUnwrap(targets[input]) { XCTAssertEqual(layout.sources[target.rawValue], [source], input) }
        }
    }

    func testAChangedButtonReachesThePlayer() throws {
        let scope = PadLayoutScope.console(key: "gamecube")
        var bindings = store.bindings(for: scope, player: 1, family: .gameCube)
        bindings["button_a"] = [.rightShoulder]
        store.setBindings(bindings, for: scope, player: 1, family: .gameCube)
        let layout = try layout(console: "gamecube")
        for target in try XCTUnwrap(LibretroPadLayouts.targets(forControllerKey: "gamecube")["button_a"]) {
            XCTAssertEqual(layout.sources[target.rawValue], [RetroPad.r.rawValue])
        }
    }

    func testNothingIsSetToAButtonItLacks() {
        for console in ConsoleCatalog.all {
            let used = store.bindings(for: .console(key: console.key), player: 1, family: .gameCube).values.joined().compactMap(\.padControl)
            XCTAssertTrue(PadFamily.gameCube.missing.isDisjoint(with: used), console.title)
        }
        for control in PadControl.allCases where !PadFamily.gameCube.missing.contains(control) {
            XCTAssertEqual(PadFamily.gameCube.control(numbered: PadFamily.gameCube.number(of: control)), control)
        }
    }

    func testAnAdapterCountsForThoseWhoReadIt() throws {
        let sdl = ConnectedPad(family: .gameCube), other = TestPads.dualSense
        let finder = GameCubePadFinderImpl(pads: Finder(pads: [sdl, other]), devices: Adapters(count: 1))
        let player = try XCTUnwrap(PadEmulator.emulator(id: BackendID.libretro, consoleKey: "gamecube"))
        XCTAssertEqual(finder.pads(seenBy: player, executable: "").map(\.reference.family), [.dualSense] + [PadFamily](repeating: .gameCube, count: 4))
        XCTAssertEqual(finder.pads(seenBy: .pcsx2, executable: ""), [sdl, other])
        XCTAssertEqual(sdl.reference.name, "GameCube Controller")
        XCTAssertTrue(sdl.isPlayable && sdl.reference.isGamepad)
    }

    /// From a pad on the TV to the saved layout.
    func testAPadOnTheTVIsSetInThePane() async throws {
        let name = "GameCubePadTests", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let tv = TVLentPadsImpl(sleep: { try? await Task.sleep(for: $0) })
        let scope = PadLayoutScope.console(key: "gamecube")
        let pane = ControlsPaneController(
            subjects: [.init(scope: scope, title: "GameCube", playerCount: 4, listPads: { [] })], store: store,
            services: .fake(monitor: JoinedPadPressMonitorImpl([TVPadPressMonitorImpl(tv: tv)]), defaults: defaults)
        )
        _ = pane.view
        let monitor = TVPadPressMonitorImpl(tv: tv)
        monitor.start()
        monitor.onChange = { state in state.pressed.forEach { XCTAssertEqual($0.key, .gameCube) } }
        let reference = ConnectedPad(family: .gameCube).reference
        pane.show(connected: [reference, reference])
        pane.choose(reference)
        XCTAssertEqual(try XCTUnwrap(pane.editor).inputs.first { $0.id == "button_a" }.map { pane.editor?.controls(for: $0) }, [.south])
        monitor.stop()
        XCTAssertFalse(tv.isWanted)
    }
}
