import HIDAccess
import PlayerControl
import os
import XCTest
@testable import LibretroPlayerLib

/// The ways guns, cameras and pads take into a game.
@MainActor
final class InputRouteTests: XCTestCase {
    private final class Time: @unchecked Sendable { var now = 100.0 }
    private let time = Time()
    private var clock: StubUptimeClock { StubUptimeClock { [time] in time.now } }

    private func packet(_ kind: StreamPacket.Kind, _ number: UInt32, _ payload: [UInt8]) -> StreamPacket {
        var packet = StreamPacket(session: 1, kind: kind, payload: Data(payload))
        packet.number = number
        return packet
    }

    /// A GameCube controller, its left stick all the way right and down.
    private func pad(_ slot: UInt8, buttons: UInt16 = 0, model: UInt8 = 3) -> [UInt8] {
        [slot, model, UInt8(buttons & 0xFF), UInt8(buttons >> 8), 0xFF, 0x7F, 0x01, 0x80, 0, 0, 0, 0, 255, 0]
    }

    private func gun(_ slot: UInt8, x: UInt8 = 0, buttons: UInt8 = 0) -> [UInt8] { [slot, 1, 0xFF, x, 0, 0, 0, 0, 0, 0, buttons, 0] }

    // MARK: - Plugged into the TV

    /// The very bytes `TVApp/src/pad.c` and the Android app's `Pad.kt` write.
    func testAPadOfTheTVIsRead() throws {
        let read = try XCTUnwrap(StreamedPad(packet(.pad, 1, pad(2, buttons: 1 << 8 | 1 << 3))))
        XCTAssertEqual(read.slot, 2)
        XCTAssertEqual(read.model, GamepadID.gameCubeKind)
        XCTAssertEqual(read.input.buttons, JoypadState([.a, .start]))
        XCTAssertEqual(read.input.analog.left, SIMD2(1, -1))
        XCTAssertEqual(read.input.analog.leftTrigger, 1)
        XCTAssertEqual(StreamedPad(bytes: read.bytes), read)
        XCTAssertEqual(StreamedPad(bytes: pad(1, model: 200))?.model, "standard")
        XCTAssertNil(StreamedPad(bytes: pad(0)))
        XCTAssertNil(StreamedPad(bytes: pad(9)))
        XCTAssertNil(StreamedPad(bytes: Array(pad(1).dropLast())))
        XCTAssertNil(StreamedPad(packet(.gun, 1, pad(1))))
    }

    func testAShortPressCountsAndSilenceLetsGo() {
        let reports = StreamedReports<StreamedPad>(clock: clock, absence: 2)
        reports.take(packet(.pad, 1, pad(1, buttons: 1)))
        reports.take(packet(.pad, 2, pad(1)))
        XCTAssertEqual(reports.take().map(\.input.buttons), [JoypadState([.b])])
        XCTAssertEqual(reports.take().map(\.input.buttons), [JoypadState()])
        reports.take(packet(.pad, 4, pad(1, buttons: 1)))
        reports.take(packet(.pad, 3, pad(1, buttons: 2)))
        XCTAssertEqual(reports.take().map(\.input.buttons), [JoypadState([.b])], "overtaken by the later one")
        time.now += 1
        XCTAssertEqual(reports.take().map(\.input), [PlayerInput()], "let go, but still there")
        time.now += 1.5
        XCTAssertTrue(reports.take().isEmpty)
        reports.take(packet(.pad, 1, pad(1)))
        XCTAssertEqual(reports.take().count, 1, "the TV app started again")
    }

    func testBothBoardsGetTheSameOnceAFrame() throws {
        let guns = StreamedReports<StreamedGun>(clock: clock, absence: 0.4), pads = StreamedReports<StreamedPad>(clock: clock, absence: 2)
        let other = ForwardedStreamInput()
        var told = 0
        let shared = SharedStreamInput(guns: guns, pads: pads) { input in
            told += 1
            var reader = SeatMessageReader()
            guard case .tvInput(let heard)? = reader.read(SeatMessage.tvInput(input).data).first else { return XCTFail() }
            other.take(heard)
        }
        guns.take(packet(.gun, 1, gun(2, x: 0x0F, buttons: 1)))
        pads.take(packet(.pad, 1, pad(1, buttons: 1)))
        XCTAssertTrue(shared.pads.isEmpty, "not before the frame")
        shared.read()
        XCTAssertEqual(other.guns, shared.guns)
        XCTAssertEqual(other.pads, shared.pads)
        XCTAssertEqual(other.pads.count, 1)
        XCTAssertEqual(StreamGuns(source: other, layouts: [:]).states().map(\.trigger), [true])
        shared.read()
        shared.read()
        XCTAssertEqual(told, 1, "nothing new while they are held")
    }

    func testTheTVsCameraIsAskedForWhileItIsWanted() {
        let camera = StreamedCamera(clock: clock)
        func status(_ has: UInt8) -> StreamPacket { packet(.status, 1, [UInt8](repeating: 0, count: 14) + [has, 0]) }
        XCTAssertFalse(camera.hasCamera)
        camera.take(status(1))
        XCTAssertTrue(camera.hasCamera)
        time.now += 3
        XCTAssertFalse(camera.hasCamera, "the TV is gone")
        camera.take(status(1))
        camera.take(status(0))
        XCTAssertFalse(camera.hasCamera, "unplugged")

        camera.take(packet(.camera, 1, [1]))
        XCTAssertNil(camera.takeCameraImage(), "nobody looks")
        XCTAssertTrue(camera.requests.isEmpty)
        camera.setWantsCamera(true)
        XCTAssertEqual(camera.requests, [StreamRequest(kind: .cameraWanted)])
        camera.take(packet(.camera, 2, [2]))
        XCTAssertEqual(camera.takeCameraImage(), Data([2]))
        XCTAssertNil(camera.takeCameraImage())
    }

    // MARK: - Plugged into the Mac

    private func adapter() -> FakeHIDDevice { FakeHIDDevice(HIDDeviceInfo(vendorID: 0x057E, productID: 0x0337)) }

    /// - Parameter sockets: status, buttons, and six axes of each.
    private func report(_ sockets: [Int: [UInt8]]) -> [UInt8] {
        [0x21] + (0 ..< 4).flatMap { sockets[$0] ?? [4] + [UInt8](repeating: 0, count: 8) }
    }

    func testTheGameCubeAdapterHasFourPads() async throws {
        let device = adapter(), access = FakeHIDAccess([device]), input = GameCubeAdapterInput(access: access, log: { XCTFail($0) })
        for _ in 0 ..< 200 where device.told.reports.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(device.told.reports, [[0x13]], "it says nothing before")
        XCTAssertFalse(input.refresh())
        let rest: [UInt8] = [0x10, 0, 0, 130, 120, 128, 128, 30, 40]
        device.report(report([1: rest, 3: [0x20, 0, 0, 128, 128, 128, 128, 0, 0]]))
        XCTAssertTrue(input.refresh())
        XCTAssertFalse(input.refresh())
        XCTAssertEqual(input.connected.map(\.id), [2, 4].map { GamepadID(kind: "gameCube", number: $0) }, "as the sockets are numbered")

        let second = input.connected[0].id
        func now(dpad: Bool = false) -> PlayerInput? { input.input(of: second, layout: nil, sticksAreDpad: dpad) }
        XCTAssertEqual(now(), PlayerInput(), "at rest wherever that is")
        device.report(report([1: [0x10, 0b1000_0001, 0b0000_1011, 230, 120, 28, 128, 210, 40]]))
        XCTAssertEqual(now()?.buttons, JoypadState([.a, .up, .start, .r, .l2]))
        XCTAssertEqual(now()?.analog.left, SIMD2(1, 0))
        XCTAssertEqual(now()?.analog.right, SIMD2(-1, 0))
        XCTAssertEqual(now()?.analog.leftTrigger, 1)
        XCTAssertEqual(now(dpad: true)?.buttons[.right], true)
        XCTAssertTrue(input.refresh(), "the fourth was pulled out")

        device.report([1, 2, 3])
        access.unplug(device)
        XCTAssertFalse(device.isOpen)
        XCTAssertTrue(input.refresh())
        XCTAssertTrue(input.connected.isEmpty)
    }

    private final class Shaker: PadShaking, StreamTelling {
        private let heard = OSAllocatedUnfairLock(initialState: [String]())
        var told: [String] { heard.withLock { $0 } }
        func shake(_ slot: Int, strength: Double) { heard.withLock { $0.append("\(slot) \(strength)") } }
        func tell(_ request: StreamRequest) { heard.withLock { $0.append("\(request.kind) \(Array(request.payload))") } }
    }

    private func wait(until isTrue: () -> Bool) async throws {
        for _ in 0 ..< 200 where !isTrue() { try await Task.sleep(for: .milliseconds(5)) }
    }

    func testTheAdaptersMotorsTurnAndRest() async throws {
        let device = adapter(), input = GameCubeAdapterInput(access: FakeHIDAccess([device]), log: { XCTFail($0) })
        device.report(report([1: [0x10, 0, 0, 128, 128, 128, 128, 0, 0]]))
        input.refresh()
        let pad = input.connected[0].id
        input.feel(WheelForces(jolt: 0.05), on: pad)
        input.feel(WheelForces(jolt: -0.8), on: pad)
        try await wait { device.told.reports.count >= 2 }
        XCTAssertEqual(device.told.reports, [[0x13], [0x11, 0, 1, 0, 0]])
        input.stopForces()
        try await wait { device.told.reports.count >= 3 }
        XCTAssertEqual(device.told.reports.last, [0x11, 0, 0, 0, 0])
        input.feel(WheelForces(jolt: 1), on: GamepadID(kind: "gameCube", number: 9))
    }

    func testPadsOfTheTVShakeUntilTheGameStops() async throws {
        final class Source: StreamedPadSource { var pads: [StreamedPad] = [] }
        let source = Source(), shaker = Shaker(), pads = StreamGamepads(source: source, shaker: shaker)
        source.pads = [2, 3].compactMap { StreamedPad(bytes: pad($0)) }
        pads.refresh()
        pads.feel(WheelForces(jolt: -0.5), on: pads.connected[0].id)
        try await wait { shaker.told.count >= 2 }
        XCTAssertEqual(shaker.told, ["2 0.5", "2 0.0"], "it ends by itself")
        pads.feel(WheelForces(jolt: 1), on: pads.connected[1].id)
        try await wait { shaker.told.count >= 3 }
        source.pads.removeLast()
        pads.refresh()
        XCTAssertEqual(shaker.told.suffix(2), ["3 1.0", "3 0.0"], "the next pad there must not shake")
    }

    func testTheTVHearsOfShakesAtOnceAndAgain() {
        let shakes = PadShakes(), tv = Shaker(), shaker = StreamPadShaker(shakes: shakes, tv: tv)
        XCTAssertTrue(shakes.requests.isEmpty)
        shaker.shake(2, strength: 1)
        shaker.shake(2, strength: 1)
        shaker.shake(9, strength: 1)
        shaker.shake(8, strength: 0.5)
        XCTAssertEqual(tv.told, ["padShakes [0, 255, 0, 0, 0, 0, 0, 0]", "padShakes [0, 255, 0, 0, 0, 0, 0, 128]"])
        XCTAssertEqual(shakes.requests, [StreamRequest(kind: .padShakes, payload: Data([0, 255, 0, 0, 0, 0, 0, 128]))])
        shaker.shake(2, strength: 0)
        shaker.shake(8, strength: 0)
        XCTAssertEqual(shakes.requests.map { Array($0.payload) }, [[0, 0, 0, 0, 0, 0, 0, 0]], "in case the last one was lost")
    }

    func testTheOtherBoardShakesPadsToo() {
        var reader = SidePacket.Reader()
        XCTAssertEqual(reader.read(SidePacket.shake(slot: 3, strength: 1).data), [.shake(slot: 3, strength: 1)])
    }

    func testTroubleWithTheAdapterIsLogged() {
        let device = adapter()
        device.refusesAll = true
        let lines = OSAllocatedUnfairLock(initialState: 0)
        let input = GameCubeAdapterInput(access: FakeHIDAccess([device]), log: { _ in lines.withLock { $0 += 1 } })
        XCTAssertEqual(lines.withLock { $0 }, 1)
        XCTAssertFalse(input.refresh())
    }

    // MARK: - Both at once

    func testPadsOfTheTVPlayBesideTheMacs() {
        final class Source: StreamedPadSource { var pads: [StreamedPad] = [] }
        final class MacPads: GamepadReading, ForceFeeling {
            let id = GamepadID(kind: "gameCube", number: 1)
            var stops = 0
            var connected: [PlayerDevices.Gamepad] { [.init(id: id, name: "Mac")] }
            func refresh() -> Bool { false }
            func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
                id == self.id ? PlayerInput(buttons: JoypadState([.x])) : nil
            }
            func feel(_ forces: WheelForces, on id: GamepadID) {}
            func stopForces() { stops += 1 }
        }
        let source = Source(), mac = MacPads(), gate = GatedGamepads(mac)
        let all = JoinedGamepads([gate, StreamGamepads(source: source, shaker: Shaker())])
        source.pads = [1, 2].compactMap { StreamedPad(bytes: pad($0, buttons: 1)) }
        XCTAssertTrue(all.refresh())
        XCTAssertFalse(all.refresh())
        let ids = all.connected.map(\.id)
        XCTAssertEqual(Set(ids).count, 3, "one of a kind at each place are two")
        func held() -> [JoypadState?] { ids.map { all.input(of: $0, layout: nil, sticksAreDpad: false)?.buttons } }
        XCTAssertEqual(held(), [JoypadState([.x]), JoypadState([.b]), JoypadState([.b])])
        gate.isOpen = false
        XCTAssertEqual(held(), [nil, JoypadState([.b]), JoypadState([.b])], "only the Mac's play elsewhere")
        XCTAssertEqual(mac.stops, 1)
        XCTAssertEqual(all.connected.count, 3, "everyone keeps theirs")
        source.pads.removeFirst()
        XCTAssertTrue(all.refresh())
        XCTAssertEqual(all.connected.map(\.id), [ids[0], ids[2]])
    }

    func testGunsOfTheTVComeBeforeTheMacs() throws {
        final class Source: StreamedGunSource { var guns: [StreamedGun] = [] }
        final class MacGuns: GunReading {
            var layouts: [Int: GunButtonLayout]?
            func states() -> [GunState] { [GunState(x: 0.5, y: 0)] }
            func use(_ layouts: [Int: GunButtonLayout]) { self.layouts = layouts }
        }
        let source = Source(), mac = MacGuns(), guns = JoinedGuns([StreamGuns(source: source, layouts: [:]), mac])
        XCTAssertEqual(guns.states().map(\.x), [0.5])
        source.guns = [try XCTUnwrap(StreamedGun(bytes: gun(1, x: 0x0F)))]
        XCTAssertEqual(guns.states().map(\.x), [1, 0.5])
        guns.use([1: .standard])
        XCTAssertEqual(mac.layouts?.count, 1)
    }

    /// Choices were saved before pads could be on the TV.
    func testOldChoicesOfPadsAreStillRead() throws {
        let old = try JSONDecoder().decode(GamepadID.self, from: Data(#"{"kind":"dualSense","number":2}"#.utf8))
        XCTAssertEqual(old, GamepadID(kind: "dualSense", number: 2))
        let tv = GamepadID(kind: "dualSense", number: 2, place: .tv)
        XCTAssertEqual(try JSONDecoder().decode(GamepadID.self, from: JSONEncoder().encode(tv)), tv)
        XCTAssertNotEqual(old, tv)
    }
}
