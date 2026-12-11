import XCTest
@testable import mamer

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

/// In-memory MAME output session: no socket, no reconnect machinery, no
/// timing. Tests push the same wire text MAME's `-output network` server
/// sends, and it reaches the service through the production line parser.
private final class FakeOutputSession: MAMEOutputSession {
    var onEvent: ((MAMEOutputEvent) -> Void)?
    private(set) var started = false
    private(set) var stopped = false
    private(set) var endpoint: (host: String, port: UInt16)?
    private var buffer = Data()

    func start(host: String, port: UInt16) {
        started = true
        endpoint = (host, port)
    }

    func stop() { stopped = true }

    /// Delivers raw protocol text exactly as it would arrive from the socket.
    func receive(_ wireText: String) {
        for event in MAMEOutputParser.parse(accumulating: &buffer, chunk: Data(wireText.utf8)) {
            onEvent?(event)
        }
    }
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

    func makeDevice(descriptor: GunDeviceDescriptor) -> LightGunDevice {
        let device = RecordingDevice(descriptor: descriptor)
        self.device = device
        return device
    }
}

/// End-to-end recoil flow: MAME output text in, gun commands out. The MAME
/// side is the in-memory `FakeOutputSession`, so no test binds a port or
/// waits on wall-clock delays. The service hops through its own queue and
/// reports on the main queue; expectations only synchronise with those hops.
final class RecoilServiceIntegrationTests: XCTestCase {
    /// Upper bound for a queue hop; never a fixed delay.
    private let hopTimeout: TimeInterval = 5

    private func descriptor(path: String) -> GunDeviceDescriptor {
        GunDeviceDescriptor(driverTypeID: "fake-gun", serialPath: path, vendorID: 1, productID: 1, locationID: 1)
    }

    /// Service wired to fakes only: fake driver registry, in-memory MAME
    /// session, and no per-game INI (never reads the user's support folder).
    private func makeService(
        config: RecoilConfig,
        detected: [GunDeviceDescriptor]
    ) -> (service: RecoilService, driver: FakeDriver, output: FakeOutputSession) {
        let driver = FakeDriver()
        driver.detectResult = detected
        let registry = LightGunDriverRegistry()
        registry.register(driver)
        let output = FakeOutputSession()
        let service = RecoilService(
            config: config,
            client: output,
            registry: registry,
            loadPluginSpecs: { [] },
            loadINI: { _ in nil }
        )
        return (service, driver, output)
    }

    /// Stops the service and waits until its queue has processed the stop.
    private func stopAndWait(_ service: RecoilService) {
        let disarmed = expectation(description: "service stopped")
        service.onSessionChanged = { armed in
            if !armed { disarmed.fulfill() }
        }
        service.stop()
        wait(for: [disarmed], timeout: hopTimeout)
    }

    func testFullSessionFromMameOutputToRecoilCommands() throws {
        let config = RecoilConfig(host: "127.0.0.1", port: 8000, screenMode: "16:9")
        let (service, driver, output) = makeService(config: config, detected: [descriptor(path: "/dev/cu.fake1")])

        let waiting = expectation(description: "waiting for MAME")
        let armed = expectation(description: "session armed")
        armed.assertForOverFulfill = false // per-gun log lines also contain "armed"
        let ended = expectation(description: "session ended")
        ended.assertForOverFulfill = false
        var lastStatus = ""
        service.onStatus = { text in
            lastStatus = text
            if text.contains("waiting") { waiting.fulfill() }
            if text.contains("armed") { armed.fulfill() }
            if text.contains("ended") { ended.fulfill() }
        }

        service.start()
        wait(for: [waiting], timeout: hopTimeout)
        XCTAssertTrue(output.started, "service must connect its MAME output session")
        XCTAssertEqual(output.endpoint?.host, "127.0.0.1")
        XCTAssertEqual(output.endpoint?.port, 8000)

        output.receive("mame_start = opwolf\r\n")
        wait(for: [armed], timeout: hopTimeout)
        let gun = try XCTUnwrap(driver.device)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertEqual(gun.descriptor.playerIndex, 1)
        XCTAssertTrue(gun.opened, "gun must open when the game starts")
        XCTAssertEqual(gun.actions.first, .enterControlMode)
        XCTAssertTrue(gun.actions.contains(.screen16x9))

        output.receive("P1_Gun_Recoil = 1\r\n")
        output.receive("P1_Gun_Recoil = 0\r\n")
        output.receive("P1_Damage = 1\r\n")
        output.receive("mame_stop = opwolf\r\n")
        wait(for: [ended], timeout: hopTimeout)
        XCTAssertEqual(gun.actions.last, .exitControlMode)
        XCTAssertTrue(gun.closed)
        XCTAssertTrue(lastStatus.contains("ended"))
        XCTAssertTrue(gun.actions.contains(.recoil(ammo: 4)), "recoil output must fire with ammo 4")
        XCTAssertTrue(gun.actions.contains(.rumble), "damage output must rumble")

        stopAndWait(service)
        XCTAssertTrue(output.stopped, "stopping the service must stop its MAME output session")
    }

    func testMixedBrandSlotsArePlayerOrdered() throws {
        let config = RecoilConfig(
            host: "127.0.0.1",
            port: 8000,
            gunSlots: [
                RecoilGunSlotConfig(serialPath: "/dev/cu.auto1"),
            ]
        )
        let (service, driver, output) = makeService(config: config, detected: [descriptor(path: "/dev/cu.auto1")])

        let waiting = expectation(description: "waiting for MAME")
        let armed = expectation(description: "armed")
        armed.assertForOverFulfill = false
        let ended = expectation(description: "ended")
        ended.assertForOverFulfill = false
        service.onStatus = { text in
            if text.contains("waiting") { waiting.fulfill() }
            if text.contains("armed") { armed.fulfill() }
            if text.contains("ended") { ended.fulfill() }
        }

        service.start()
        wait(for: [waiting], timeout: hopTimeout)

        // One chunk carrying the whole session, like a burst from the socket.
        output.receive("mame_start = opwolf\r\nP1_Gun_Recoil = 1\r\nP2_Gun_Recoil = 1\r\nmame_stop = opwolf\r\n")
        wait(for: [armed, ended], timeout: hopTimeout)

        let gun = try XCTUnwrap(driver.device)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertTrue(gun.actions.contains(.recoil(ammo: 4)))

        stopAndWait(service)
    }

    func testGameStartFromInjectedSessionBuildsGunSession() throws {
        let (service, driver, output) = makeService(
            config: RecoilConfig(host: "127.0.0.1", port: 8000),
            detected: [descriptor(path: "/dev/cu.fake1")]
        )

        let waiting = expectation(description: "waiting for MAME")
        let armed = expectation(description: "session armed")
        armed.assertForOverFulfill = false
        service.onStatus = { text in
            if text.contains("waiting") { waiting.fulfill() }
            if text.contains("armed") { armed.fulfill() }
        }

        service.start()
        wait(for: [waiting], timeout: hopTimeout)
        XCTAssertTrue(output.started, "service must start the injected session")

        // Deliver mame_start through the fake session instead of a socket.
        output.onEvent?(.gameStart("opwolf"))
        wait(for: [armed], timeout: hopTimeout)

        let gun = try XCTUnwrap(driver.device)
        XCTAssertTrue(gun.opened)
        XCTAssertEqual(gun.descriptor.playerIndex, 1)
        XCTAssertEqual(gun.descriptor.playerLabel, "P1")
        XCTAssertEqual(gun.actions.first, .enterControlMode)

        stopAndWait(service)
    }
}
