import XCTest
@testable import OmniEmu

/// One serial instance per `make()` call, like the real POSIXSerialPort.
private final class SerialFactory {
    var failOpen = false
    private(set) var ports: [FakeSerialPort] = []

    func make() -> SerialPortWriting {
        let port = FakeSerialPort()
        port.failOpen = failOpen
        ports.append(port)
        return port
    }

    /// Port keyed by the path it was opened on, so dictionary-ordered
    /// iteration in the controller never makes assertions order-dependent.
    func port(path: String) -> FakeSerialPort {
        ports.first { $0.openedWith?.path == path }!
    }
}

/// Serial port whose writes of chosen commands throw, so best-effort
/// paths (closing) can be checked.
private final class CommandRejectingSerialPort: SerialPortWriting {
    private struct WriteRejected: Error {}
    let rejected: Set<[UInt8]>
    private(set) var writes: [[UInt8]] = []
    private(set) var closed = false

    init(rejecting rejected: Set<[UInt8]>) {
        self.rejected = rejected
    }

    func open(path: String, baud: Int) throws {}

    func write(_ bytes: [UInt8]) throws {
        guard !rejected.contains(bytes) else { throw WriteRejected() }
        writes.append(bytes)
    }

    func close() { closed = true }
}

private final class FakePortScanner: PortScanning {
    var ports: [SerialPortInfo] = []
    func scan() -> [SerialPortInfo] { ports }
}

final class GunSerialControllerTests: XCTestCase {
    private var queue: DispatchQueue!
    private var factory: SerialFactory!
    private var controller: GunSerialController!
    private var logs: [String] = []

    override func setUp() {
        super.setUp()
        queue = DispatchQueue(label: "test.gun-serial")
        factory = SerialFactory()
        logs = []
    }

    private func makeController(ports: [SerialPortInfo],
                                playerForPID: @escaping (Int32) -> Int? = { _ in nil }) {
        let scanner = FakePortScanner()
        scanner.ports = ports
        controller = GunSerialController(
            scanner: scanner,
            playerForPID: playerForPID,
            makeSerial: { self.factory.make() },
            queue: queue,
            log: { self.logs.append($0) }
        )
    }

    /// Flushes the controller's queue so assertions see settled state.
    private func flush() {
        queue.sync {}
    }

    private static func reaperPort(_ path: String, pid: Int, location: Int) -> SerialPortInfo {
        SerialPortInfo(path: path, vendorID: 0x0483, productID: pid, locationID: location)
    }

    private func attach(pid: Int32, location: UInt64?, player: Int? = nil, id: UInt64 = 1) {
        controller.gunAttached(GunAttachEvent(id: id, name: "gun", pid: pid,
                                              locationID: location, player: player))
        flush()
    }

    private func pull(pid: Int32, player: Int? = nil, id: UInt64 = 1) {
        controller.triggerPulled(GunTriggerEvent(id: id, pid: pid, player: player))
        flush()
    }

    // MARK: - Player window

    func testStartupWindowShowsPlayerNumber() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        let port = try XCTUnwrap(factory.ports.first)
        XCTAssertEqual(port.openedWith?.path, "/dev/cu.a")
        XCTAssertEqual(port.openedWith?.baud, 115200)
        XCTAssertEqual(port.openedWith?.baud, RS3ReaperDriver.serialBaudRate)
        XCTAssertEqual(port.writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testPersistedPlayerAssignmentBeatsScanOrder() throws {
        makeController(ports: [
            Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1),
            Self.reaperPort("/dev/cu.b", pid: 0x5751, location: 2),
        ], playerForPID: { $0 == 0x5750 ? 2 : nil })
        attach(pid: 0x5750, location: 1)
        attach(pid: 0x5751, location: 2, id: 2)

        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes, [Array("ZS".utf8), Array("Z2".utf8)])
        XCTAssertEqual(factory.port(path: "/dev/cu.b").writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    /// Regression: a gun with no persisted player earlier in scan order
    /// used to take player 1 positionally and bump the gun persisted as
    /// player 1 to player 2.
    func testPersistedPlayerBeatsEarlierUnidentifiedGun() throws {
        makeController(ports: [
            Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1),
            Self.reaperPort("/dev/cu.b", pid: 0x5751, location: 2),
        ], playerForPID: { $0 == 0x5751 ? 1 : nil })
        attach(pid: 0x5750, location: 1)
        attach(pid: 0x5751, location: 2, id: 2)

        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes, [Array("ZS".utf8), Array("Z2".utf8)])
        XCTAssertEqual(factory.port(path: "/dev/cu.b").writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testVirtualMouseMatchesPhysicalPortByProductSlot() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        // Virtual-HID mode: the HID event carries the virtual mouse PID and
        // no usable USB location; the physical port matches by slot.
        attach(pid: 0x6001, location: nil, player: 1)

        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testTriggerWithoutKnownPlayerUsesAttachOrder() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1)
        pull(pid: 0x5750)

        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes,
                       [Array("ZS".utf8), Array("Z1".utf8), Array("Z1".utf8)])
    }

    func testOpenFailureLogsAndNeverBreaksInput() {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        factory.failOpen = true
        attach(pid: 0x5750, location: 1, player: 1)

        XCTAssertTrue(logs.contains { $0.contains("could not open") })
        // A trigger with nothing open is a quiet no-op, not a crash.
        pull(pid: 0x5750, player: 1)
    }

    // MARK: - Fire-lights mode

    func testFlashingModeSendsZRAndStopsPullWrites() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.enterFlashingMode()
        flush()
        let port = factory.port(path: "/dev/cu.a")
        XCTAssertEqual(port.writes, [Array("ZS".utf8), Array("Z1".utf8), Array("ZR".utf8)])

        // Firmware animates the pull; no serial write, no recoil.
        pull(pid: 0x5750, player: 1)
        XCTAssertEqual(port.writes.count, 3)
    }

    func testLateAttachGoesStraightToFlashingWithoutFiring() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        controller.enterFlashingMode()
        flush()

        attach(pid: 0x5750, location: 1, player: 1)

        // No Z(player): hotplug must never fire the gun.
        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes, [Array("ZS".utf8), Array("ZR".utf8)])
    }

    func testResumeAfterFlashingReopensInFlashingMode() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)
        controller.enterFlashingMode()
        controller.suspend(for: "game launch")
        controller.resume()
        flush()

        let second = try XCTUnwrap(factory.ports.last)
        XCTAssertEqual(second.writes, [Array("ZS".utf8), Array("ZR".utf8)])
    }

    // MARK: - Trigger routing

    func testTriggerRoutesByGunIdentityNotPlayer() throws {
        // Persisted players reversed relative to scan order: gun A (first
        // port) is player 2, gun B player 1. A pull on gun A must fire
        // gun A's port even though its player number is 2.
        makeController(ports: [
            Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1),
            Self.reaperPort("/dev/cu.b", pid: 0x5751, location: 2),
        ], playerForPID: { $0 == 0x5750 ? 2 : 1 })
        attach(pid: 0x5750, location: 1, player: 2, id: 10)
        attach(pid: 0x5751, location: 2, player: 1, id: 20)

        pull(pid: 0x5750, id: 10)

        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes,
                       [Array("ZS".utf8), Array("Z2".utf8), Array("Z2".utf8)])
        XCTAssertEqual(factory.port(path: "/dev/cu.b").writes,
                       [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testVirtualGunRoutesByProductSlotEvenWithSwappedStore() throws {
        // Simulates a stale gun-players.json that disagrees with the dext's
        // fixed slot map: store says 0x5750 is player 2. The virtual slot 1
        // gun must still match the 0x5750 port (product identity), so a
        // trigger can never fire the other gun.
        makeController(ports: [
            Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1),
            Self.reaperPort("/dev/cu.b", pid: 0x5751, location: 2),
        ], playerForPID: { $0 == 0x5750 ? 2 : 1 })
        attach(pid: 0x6001, location: nil, player: 1, id: 10)
        attach(pid: 0x6002, location: nil, player: 2, id: 20)

        pull(pid: 0x6001, player: 1, id: 10)

        let portA = factory.port(path: "/dev/cu.a")
        let portB = factory.port(path: "/dev/cu.b")
        // Display numbers follow the injected store (swapped), but routing
        // must stay on the gun that was pulled.
        XCTAssertEqual(portA.writes, [Array("ZS".utf8), Array("Z2".utf8), Array("Z2".utf8)])
        XCTAssertEqual(portB.writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    // MARK: - Detach, suspension

    func testDetachClosesPort() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.gunDetached(GunDetachEvent(id: 1, pid: 0x5750, locationID: 1))
        flush()

        let port = try XCTUnwrap(factory.ports.first)
        XCTAssertTrue(port.closed)
        XCTAssertEqual(port.writes.last, Array("ZX".utf8))
    }

    func testSuspendYieldsPortsAndResumeRetakesThem() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.suspend(for: "MAME session armed")
        flush()
        let first = factory.port(path: "/dev/cu.a")
        XCTAssertTrue(first.closed)
        XCTAssertEqual(first.writes.last, Array("ZX".utf8))

        // Trigger pulls during a game never write to the port.
        let writeCount = first.writes.count
        pull(pid: 0x5750, player: 1)
        XCTAssertEqual(first.writes.count, writeCount)

        controller.resume()
        flush()
        // Re-open creates a fresh instance on the same path; still inside
        // the player window, it re-shows the player number.
        let second = try XCTUnwrap(factory.ports.last)
        XCTAssertEqual(second.writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testSuspendKeepsFirstReason() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.suspend(for: "game launch")
        controller.suspend(for: "MAME session armed")
        controller.resume() // one resume, not two
        flush()

        // A single resume re-opens exactly once.
        XCTAssertEqual(factory.ports.count, 2)
    }

    /// Regression: suspension was one shared flag, so the first owner to
    /// resume reopened the ports under an owner still using them.
    func testResumeForOneOwnerKeepsPortsClosedWhileAnotherHoldsThem() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.suspend(for: "game launch")
        controller.suspend(for: "MAME session armed")
        controller.resume(for: "MAME session armed")
        flush()
        // The game still owns the ports: nothing was reopened.
        XCTAssertEqual(factory.ports.count, 1)

        controller.resume(for: "game launch")
        flush()
        XCTAssertEqual(factory.ports.count, 2)
        XCTAssertEqual(factory.ports.last?.writes, [Array("ZS".utf8), Array("Z1".utf8)])
    }

    func testSuspendTwiceForOneOwnerIsASingleHold() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.suspend(for: "MAME session armed")
        controller.suspend(for: "MAME session armed")
        controller.resume(for: "MAME session armed")
        flush()

        XCTAssertEqual(factory.ports.count, 2)
    }

    func testResumeForOwnerThatHoldsNothingChangesNothing() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.resume(for: "MAME session armed")
        flush()
        XCTAssertEqual(factory.ports.count, 1)

        controller.suspend(for: "game launch")
        controller.resume(for: "MAME session armed")
        flush()
        XCTAssertEqual(factory.ports.count, 1)
        XCTAssertTrue(factory.port(path: "/dev/cu.a").closed)
    }

    func testShutdownLeavesGunInSelfControl() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)

        controller.shutdown()
        flush()

        let port = factory.port(path: "/dev/cu.a")
        XCTAssertTrue(port.closed)
        XCTAssertEqual(port.writes.last, Array("ZX".utf8))
    }

    // MARK: - Flashing mode while suspended, close failures

    /// The player window can elapse while a game holds the ports: nothing
    /// is written then, and the resume opens straight into fire lights.
    func testPlayerWindowElapsingWhileSuspendedResumesIntoFireLights() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)
        controller.suspend(for: "game launch")
        flush()
        let first = factory.port(path: "/dev/cu.a")
        let writesWhileSuspended = first.writes

        controller.enterFlashingMode()
        flush()
        XCTAssertEqual(first.writes, writesWhileSuspended)

        controller.resume(for: "game launch")
        flush()
        XCTAssertEqual(factory.ports.last?.writes, [Array("ZS".utf8), Array("ZR".utf8)])
    }

    /// Entering the mode twice sends ZR once.
    func testEnteringFlashingModeTwiceWritesOnce() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        attach(pid: 0x5750, location: 1, player: 1)
        controller.enterFlashingMode()
        controller.enterFlashingMode()
        flush()
        XCTAssertEqual(factory.port(path: "/dev/cu.a").writes.filter { $0 == Array("ZR".utf8) }.count, 1)
    }

    func testThePlayerWindowEndsByItself() throws {
        makeController(ports: [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)])
        var waits: [(seconds: TimeInterval, end: @Sendable () -> Void)] = []
        controller.start { waits.append(($0, $1)) }
        attach(pid: 0x5750, location: 1, player: 1)
        XCTAssertEqual(waits.map(\.seconds), [30])
        XCTAssertFalse(factory.port(path: "/dev/cu.a").writes.contains(Array("ZR".utf8)))
        try XCTUnwrap(waits.first).end()
        flush()
        XCTAssertTrue(factory.port(path: "/dev/cu.a").writes.contains(Array("ZR".utf8)))
    }

    /// A gun that rejects the exit command still has its port closed, and
    /// the failure is logged instead of swallowed.
    func testCloseLogsRejectedExitAndStillCloses() throws {
        let port = CommandRejectingSerialPort(rejecting: [Array("ZX".utf8)])
        let scanner = FakePortScanner()
        scanner.ports = [Self.reaperPort("/dev/cu.a", pid: 0x5750, location: 1)]
        controller = GunSerialController(scanner: scanner, playerForPID: { _ in nil }, makeSerial: { port }, queue: queue,
                                         log: { self.logs.append($0) })
        attach(pid: 0x5750, location: 1, player: 1)

        controller.shutdown()
        flush()

        XCTAssertTrue(port.closed)
        XCTAssertTrue(logs.contains { $0.contains("/dev/cu.a") && $0.contains("failed") })
        XCTAssertTrue(logs.contains("GunLED: closed /dev/cu.a"))
    }
}
