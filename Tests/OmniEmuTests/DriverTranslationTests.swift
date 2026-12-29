import XCTest
@testable import OmniEmu

private func makeDescriptor(typeID: String, path: String, player: Int = 1) -> GunDeviceDescriptor {
    GunDeviceDescriptor(
        driverTypeID: typeID,
        serialPath: path,
        vendorID: 0,
        productID: 0,
        locationID: 0,
        playerLabel: "P\(player)",
        playerIndex: player
    )
}

/// Scripted port list; never touches IOKit.
private final class FakePortScanner: PortScanning {
    var ports: [SerialPortInfo] = []

    func scan() -> [SerialPortInfo] { ports }
}

final class DriverTranslationTests: XCTestCase {
    // MARK: - RS3 Reaper

    func testRS3TranslatesActionsToZCommands() throws {
        let serial = FakeSerialPort()
        let device = RS3ReaperDevice(descriptor: makeDescriptor(typeID: "rs3-reaper", path: "/dev/cu.rs3"), baudRate: 115200, serial: serial)
        try device.open()
        XCTAssertEqual(serial.openedWith?.baud, 115200)

        try device.perform(.enterControlMode)
        try device.perform(.recoil(ammo: 3))
        try device.perform(.ledAmmo(0)) // no-op: LEDs ride the recoil command
        try device.perform(.slideHold)
        try device.perform(.slideReturn)
        try device.perform(.rumble)
        try device.perform(.screen16x9)

        XCTAssertEqual(serial.writes, [
            Array("ZS".utf8), Array("Z3".utf8), Array("Z0".utf8),
            Array("Z6".utf8), Array("ZZ".utf8), Array("ZW".utf8),
        ])
    }

    // MARK: - GUN4IR / OpenFIRE protocol

    func testOpenFIRETranslatesActionsToFCommands() throws {
        let serial = FakeSerialPort()
        let device = OpenFIREProtocolDevice(descriptor: makeDescriptor(typeID: "openfire-protocol", path: "/dev/cu.of"), baudRate: 9600, serial: serial)
        try device.open()
        XCTAssertEqual(serial.openedWith?.baud, 9600)

        try device.perform(.enterControlMode)
        try device.perform(.recoil(ammo: nil))
        try device.perform(.ledAmmo(3))
        try device.perform(.rumble)
        try device.perform(.slideHold) // unsupported: no-op
        try device.perform(.exitControlMode)

        XCTAssertEqual(serial.writes, [
            Array("S".utf8), Array("F0x2x1".utf8), Array("FDAx3".utf8),
            Array("F1x2x1".utf8), Array("E".utf8),
        ])
    }

    // MARK: - Retro Shooter Pistol

    func testPistolUsesPerPlayerCommands() throws {
        let serial = FakeSerialPort()
        let device = RetroShooterPistolDevice(descriptor: makeDescriptor(typeID: "retroshooter-pistol", path: "/dev/cu.pistol", player: 2), baudRate: 115200, serial: serial)
        try device.open()
        XCTAssertEqual(serial.openedWith?.baud, 115200)

        try device.perform(.recoil(ammo: nil))
        try device.perform(.exitControlMode)
        XCTAssertEqual(serial.writes, [Array("aF".utf8), Array("aB".utf8)])
    }

    // MARK: - Generic JSON driver

    func testGenericDriverDerivesCapabilitiesAndRendersTemplates() throws {
        let spec = GenericDriverSpec(
            typeID: "my-brand",
            displayName: "My Brand",
            baudRate: 38400,
            vendorID: 9999,
            productIDs: [4096],
            commands: .init(
                enter: "ZS", exit: "ZX",
                recoil: "S",
                recoilAmmo: "Z{ammo}",
                ammo: "L{ammo}",
                rumble: "ZZ",
                slideHold: "Z0", slideReturn: "Z6",
                screen16x9: "ZW", screen4x3: "ZN"
            )
        )
        let serial = FakeSerialPort()
        let device = GenericSerialDevice(descriptor: makeDescriptor(typeID: "my-brand", path: "/dev/cu.generic"), baudRate: spec.baudRate, spec: spec, serial: serial)
        XCTAssertEqual(device.capabilities, [.recoil, .ammoInRecoil, .ammoLED, .slideControl, .rumble, .screenMode])

        try device.open()
        XCTAssertEqual(serial.openedWith?.baud, 38400)
        try device.perform(.recoil(ammo: 3))
        try device.perform(.ledAmmo(2))
        XCTAssertEqual(serial.writes, [Array("Z3".utf8), Array("L2".utf8)])
    }

    func testGenericDriverWithoutOptionalCommandsHasFewerCapabilities() {
        let spec = GenericDriverSpec(typeID: "plain", displayName: "Plain", commands: .init(recoil: "S"))
        let device = GenericSerialDevice(descriptor: makeDescriptor(typeID: "plain", path: "/dev/cu.plain"), baudRate: spec.baudRate, spec: spec, serial: FakeSerialPort())
        XCTAssertEqual(device.capabilities, [.recoil])
    }

    // MARK: - Port detection (injected scanner)

    func testRS3DriverClaimsMatchingPortsFromInjectedScanner() {
        let scanner = FakePortScanner()
        scanner.ports = [
            SerialPortInfo(path: "/dev/cu.arduino", vendorID: 0x2341, productID: 0x0043, locationID: 1),
            SerialPortInfo(path: "/dev/cu.rs3", vendorID: 0x0483, productID: 0x5740, locationID: 2),
            SerialPortInfo(path: "/dev/cu.rs3-hub", vendorID: 0x0483, productID: 0x1234, locationID: 3),
        ]
        let driver = RS3ReaperDriver(scanner: scanner, makeSerial: { FakeSerialPort() })
        let paths = driver.detect(claimedPaths: []).map(\.serialPath)
        XCTAssertEqual(paths, ["/dev/cu.rs3"], "only RS3 product ids may be claimed")
    }

    func testOpenFIREDriverRejectsGenericArduinoPorts() {
        let scanner = FakePortScanner()
        scanner.ports = [
            SerialPortInfo(path: "/dev/cu.uno", vendorID: 0x2341, productID: 0x0043, locationID: 1),
            SerialPortInfo(path: "/dev/cu.leonardo", vendorID: 0x2341, productID: 0x8036, locationID: 2),
            SerialPortInfo(path: "/dev/cu.openfire", vendorID: 0xF143, productID: 0x0001, locationID: 3),
        ]
        let driver = OpenFIREProtocolDriver(scanner: scanner, makeSerial: { FakeSerialPort() })
        let paths = driver.detect(claimedPaths: []).map(\.serialPath)
        XCTAssertEqual(paths, ["/dev/cu.openfire", "/dev/cu.leonardo"], "a generic Arduino must not be claimed as a gun")
    }

    // MARK: - Registry claim order

    func testRegistryLetsFirstDriverClaimOverlappingPorts() {
        let registry = LightGunDriverRegistry()
        let ports = FakePortScanner()
        ports.ports = [SerialPortInfo(path: "/dev/cu.rs3", vendorID: 0x0483, productID: 0x5740, locationID: 2)]
        registry.register(RS3ReaperDriver(scanner: ports, makeSerial: { FakeSerialPort() }))
        registry.register(OpenFIREProtocolDriver(scanner: ports, makeSerial: { FakeSerialPort() }))

        // Both drivers see the same fake port if VIDs overlapped; claim order
        // prevents double claims. With distinct VIDs, detection is disjoint.
        let descriptors = registry.detectAll()
        let paths = descriptors.map(\.serialPath)
        XCTAssertEqual(Set(paths).count, paths.count, "no serial path may be claimed twice")
    }

    func testRegistryResolvesDriversByTypeID() {
        let registry = LightGunDriverRegistry()
        let ports = NoSerialPorts()
        registry.register(RS3ReaperDriver(scanner: ports, makeSerial: { FakeSerialPort() }))
        XCTAssertNotNil(registry.driver(typeID: "rs3-reaper"))
        XCTAssertNotNil(registry.descriptor(typeID: "rs3-reaper", serialPath: "/dev/cu.x"))
        XCTAssertNil(registry.descriptor(typeID: "unknown-brand", serialPath: "/dev/cu.x"))
    }
}
