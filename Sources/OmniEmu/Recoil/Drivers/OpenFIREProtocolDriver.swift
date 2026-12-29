import Foundation

/// GUN4IR / OpenFIRE / GUN4ALL share one serial feedback protocol (9600 8N1):
/// - "S" enters serial feedback mode, "E" exits it
/// - "F0" solenoid: x0 off, x1 on, x2x# pulse # times
/// - "F1" rumble: same shape
/// - "F2"/"F3"/"F4" RGB red/green/blue: x1x# intensity 0-255
/// - "FDAx#" ammo display, "FDLx#" life display
///
/// One driver class per brand because detection differs (VID/PID); the
/// command translation is identical, so they share a device implementation.
final class OpenFIREProtocolDriver: LightGunDriver {
    var typeID: String { "openfire-protocol" }
    var displayName: String { "GUN4IR / OpenFIRE" }
    var baudRate: Int { 9600 }

    /// Vendor ids this protocol family appears under. Kept in one place so
    /// JSON plugins and future brands can reuse the command translation.
    static let vendorIDs: [Int] = [
        0xF143, // OpenFIRE
        0x2341, // Arduino Pro Micro (GUN4IR default)
    ]

    /// Accepted product ids per vendor. The Arduino vendor id is shared by
    /// every Arduino board, so it must always carry a product filter:
    /// otherwise an Uno/Mega (or any other sketch board) would be claimed as
    /// a gun and receive feedback writes.
    ///
    /// 0x8036/0x8037 are the Arduino Leonardo/Micro (ATmega32U4) ids used by
    /// GUN4IR builds.
    /// TODO: confirm OpenFIRE's PID for the dedicated 0xF143 vendor against
    /// its firmware USB descriptors (TeamOpenFIRE/OpenFIRE-Firmware,
    /// src/boards/.../usb_descriptors.c) and tighten that entry.
    static let productIDsByVendor: [Int: Set<Int>] = [
        0xF143: [0x0001],
        0x2341: [0x8036, 0x8037],
    ]

    private let scanner: PortScanning
    private let makeSerial: () -> SerialPortWriting

    init(scanner: PortScanning, makeSerial: @escaping () -> SerialPortWriting) {
        self.scanner = scanner
        self.makeSerial = makeSerial
    }

    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor] {
        var ports: [SerialPortInfo] = []
        for vendor in Self.vendorIDs {
            // A vendor without an allowlist claims nothing: never fall back
            // to "all products of this vendor".
            ports += scanner.scan(vendorID: vendor, productIDs: Self.productIDsByVendor[vendor] ?? [])
        }
        return ports
            .filter { !claimedPaths.contains($0.path) }
            .map { port in
                GunDeviceDescriptor(
                    driverTypeID: typeID,
                    serialPath: port.path,
                    vendorID: port.vendorID,
                    productID: port.productID,
                    locationID: port.locationID
                )
            }
    }

    func makeDevice(descriptor: GunDeviceDescriptor) -> LightGunDevice {
        OpenFIREProtocolDevice(descriptor: descriptor, baudRate: baudRate, serial: makeSerial())
    }
}

final class OpenFIREProtocolDevice: SerialLightGunDevice, LightGunDevice {
    init(descriptor: GunDeviceDescriptor, baudRate: Int, serial: SerialPortWriting) {
        super.init(
            descriptor: descriptor,
            capabilities: [.recoil, .ammoLED, .rumble],
            baudRate: baudRate,
            serial: serial
        )
    }

    func perform(_ action: GunAction) throws {
        let text: String?
        switch action {
        case .enterControlMode: text = "S"
        case .exitControlMode: text = "E"
        case .recoil: text = "F0x2x1" // pulse the solenoid once
        case .ledAmmo(let count): text = "FDAx\(min(max(count, 0), 255))"
        case .rumble: text = "F1x2x1"
        case .slideHold, .slideReturn, .screen16x9, .screen4x3:
            text = nil // no slide, no screen-mode commands in this protocol
        }
        if let text {
            try write(text)
        }
    }
}
