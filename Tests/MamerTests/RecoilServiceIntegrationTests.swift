import XCTest
import Network
@testable import mamer

/// Fake MAME `-output network` server: accepts one connection and replays a
/// scripted game session.
private final class FakeMAMEServer: @unchecked Sendable {
    private let listener: NWListener
    private let script: [(line: String, delay: TimeInterval)]
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "test.mame.server")
    private(set) var accepted = false

    init(port: UInt16, script: [(String, TimeInterval)]) throws {
        self.script = script
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
    }

    func start() {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.accepted = true
            self.connections.append(connection)
            connection.start(queue: self.queue)
            self.send(connection: connection, index: 0)
        }
        listener.start(queue: queue)
    }

    func stop() {
        for connection in connections { connection.cancel() }
        listener.cancel()
    }

    private func send(connection: NWConnection, index: Int) {
        guard index < script.count else { return }
        let step = script[index]
        queue.asyncAfter(deadline: .now() + step.delay) {
            connection.send(content: Data(step.line.utf8), completion: .contentProcessed { _ in
                self.send(connection: connection, index: index + 1)
            })
        }
    }
}

/// Records commands from a RecoilService-fed session.
private final class RecordingDevice: LightGunDevice {
    let descriptor: GunDeviceDescriptor
    let capabilities: Set<RecoilCapability> = [.recoil, .ammoInRecoil, .rumble, .screenMode]
    private(set) var actions: [GunAction] = []
    private(set) var opened = false
    private(set) var closed = false

    init(descriptor: GunDeviceDescriptor) { self.descriptor = descriptor }

    func open() throws { opened = true }
    func perform(_ action: GunAction) throws { actions.append(action) }
    func sendRaw(_ bytes: [UInt8]) throws {}
    func close() { closed = true }
}

/// In-memory MAME output session: no socket lifecycle or reconnect machinery.
private final class FakeOutputSession: MAMEOutputSession {
    var onEvent: ((MAMEOutputEvent) -> Void)?
    private(set) var started = false
    private(set) var stopped = false

    func start(host: String, port: UInt16) { started = true }
    func stop() { stopped = true }
}

/// Deterministic fake driver so the test needs no real hardware.
private final class FakeDriver: LightGunDriver {
    let typeID = "fake-gun"
    let displayName = "Fake Gun"
    let baudRate = 9600
    var device: RecordingDevice?
    var detectResult: [GunDeviceDescriptor] = []

    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor] {
        detectResult.filter { !claimedPaths.contains($0.serialPath) }
    }

    func makeDevice(descriptor: GunDeviceDescriptor, baudRate: Int) -> LightGunDevice {
        let device = RecordingDevice(descriptor: descriptor)
        self.device = device
        return device
    }
}

final class RecoilServiceIntegrationTests: XCTestCase {
    func testFullSessionFromMameOutputServerToRecoilCommands() throws {
        let port: UInt16 = 8123
        let server = try FakeMAMEServer(port: port, script: [
            ("mame_start = opwolf\r\n", 0.1),
            ("P1_Gun_Recoil = 1\r\n", 0.2),
            ("P1_Gun_Recoil = 0\r\n", 0.3),
            ("P1_Damage = 1\r\n", 0.4),
            ("mame_stop = opwolf\r\n", 0.5),
        ])
        server.start()
        defer { server.stop() }

        let driver = FakeDriver()
        driver.detectResult = [GunDeviceDescriptor(driverTypeID: "fake-gun", serialPath: "/dev/cu.fake1", vendorID: 1, productID: 1, locationID: 1)]
        let registry = LightGunDriverRegistry()
        registry.register(driver)

        let config = RecoilConfig(host: "127.0.0.1", port: port, screenMode: "16:9")
        let service = RecoilService(config: config, registry: registry, loadPluginSpecs: { [] })

        let armed = expectation(description: "session armed")
        armed.assertForOverFulfill = false // per-gun log lines also contain "armed"
        let ended = expectation(description: "session ended")
        ended.assertForOverFulfill = false
        var lastStatus = ""
        service.onStatus = { text in
            lastStatus = text
            if text.contains("armed") { armed.fulfill() }
            if text.contains("ended") { ended.fulfill() }
        }

        service.start()
        wait(for: [armed], timeout: 5)
        XCTAssertTrue(server.accepted, "client must connect to the MAME server")
        let gun = try XCTUnwrap(driver.device)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertTrue(gun.opened, "gun must open when the game starts")
        XCTAssertEqual(gun.actions.first, .enterControlMode)
        XCTAssertTrue(gun.actions.contains(.screen16x9))

        wait(for: [ended], timeout: 5)
        XCTAssertEqual(gun.actions.last, .exitControlMode)
        XCTAssertTrue(gun.closed)
        XCTAssertTrue(lastStatus.contains("ended"))
        XCTAssertTrue(gun.actions.contains(.recoil(ammo: 4)), "recoil output must fire with ammo 4")
        XCTAssertTrue(gun.actions.contains(.rumble), "damage output must rumble")

        service.stop()
    }

    func testMixedBrandSlotsArePlayerOrdered() throws {
        let port: UInt16 = 8124
        let server = try FakeMAMEServer(port: port, script: [
            ("mame_start = opwolf\r\n", 0.1),
            ("P1_Gun_Recoil = 1\r\n", 0.2),
            ("P2_Gun_Recoil = 1\r\n", 0.3),
            ("mame_stop = opwolf\r\n", 0.4),
        ])
        server.start()
        defer { server.stop() }

        let driver = FakeDriver()
        let registry = LightGunDriverRegistry()
        registry.register(driver)

        let config = RecoilConfig(
            host: "127.0.0.1",
            port: port,
            gunSlots: [
                RecoilGunSlotConfig(serialPath: "/dev/cu.auto1"),
            ]
        )
        driver.detectResult = [GunDeviceDescriptor(driverTypeID: "fake-gun", serialPath: "/dev/cu.auto1", vendorID: 1, productID: 1, locationID: 1)]

        let service = RecoilService(config: config, registry: registry, loadPluginSpecs: { [] })
        let armed = expectation(description: "armed")
        armed.assertForOverFulfill = false
        let ended = expectation(description: "ended")
        ended.assertForOverFulfill = false
        service.onStatus = { text in
            if text.contains("armed") { armed.fulfill() }
            if text.contains("ended") { ended.fulfill() }
        }
        service.start()
        wait(for: [armed, ended], timeout: 5)
        let gun = try XCTUnwrap(driver.device)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertTrue(gun.actions.contains(.recoil(ammo: 4)))
        service.stop()
    }

    func testGameStartFromInjectedSessionBuildsGunSession() throws {
        let driver = FakeDriver()
        driver.detectResult = [GunDeviceDescriptor(driverTypeID: "fake-gun", serialPath: "/dev/cu.fake1", vendorID: 1, productID: 1, locationID: 1)]
        let registry = LightGunDriverRegistry()
        registry.register(driver)

        let output = FakeOutputSession()
        let service = RecoilService(
            config: RecoilConfig(host: "127.0.0.1", port: 8000),
            client: output,
            registry: registry,
            loadPluginSpecs: { [] }
        )

        let waiting = expectation(description: "waiting for MAME")
        let armed = expectation(description: "session armed")
        armed.assertForOverFulfill = false
        service.onStatus = { text in
            if text.contains("waiting") { waiting.fulfill() }
            if text.contains("armed") { armed.fulfill() }
        }

        service.start()
        wait(for: [waiting], timeout: 5)
        XCTAssertTrue(output.started, "service must start the injected session")

        // Deliver mame_start through the fake session instead of a socket.
        output.onEvent?(.gameStart("opwolf"))
        wait(for: [armed], timeout: 5)

        let gun = try XCTUnwrap(driver.device)
        XCTAssertTrue(gun.opened)
        XCTAssertEqual(gun.descriptor.playerIndex, 1)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertEqual(gun.actions.first, .enterControlMode)

        service.stop()
    }
}
