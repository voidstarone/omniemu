import Foundation
import GunIdentity

/// Retro Shooter RS3 Reaper. Serial protocol (Retro Shooter manual §6):
/// 115200 8N1, two-character commands. "Z1"..."Z5" fire slide+recoil once
/// and set ammo LEDs in the same command; "Z0"/"Z6" hold/return the slide;
/// "ZZ" rumbles; "ZW"/"ZN" set screen mode.
final class RS3ReaperDriver: LightGunDriver {
    /// Retro Shooter RS3 Reaper guns, VID 0x0483: PIDs 0x5750 (P1) /
    /// 0x5751 (P2) on the cabinet, 0x5740/0x5741 in the manual — the
    /// shared table `PhysicalGunIdentity.rs3ReaperProductIDs`, which
    /// `GunModel.rs3ReaperPIDs` is built from too. The guns' USB hub
    /// reports its own product id and must not be claimed as a gun.
    static let vendorID = PhysicalGunIdentity.vendorID
    static let productIDs: Set<Int> = PhysicalGunIdentity.rs3ReaperProductIDs
    /// Serial speed of the gun's CDC port (manual §6: 115200 8N1).
    static let serialBaudRate = 115200

    private let scanner: PortScanning
    private let makeSerial: () -> SerialPortWriting

    init(scanner: PortScanning, makeSerial: @escaping () -> SerialPortWriting) {
        self.scanner = scanner
        self.makeSerial = makeSerial
    }

    var typeID: String { "rs3-reaper" }
    var displayName: String { "RS3 Reaper" }
    var baudRate: Int { Self.serialBaudRate }

    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor] {
        scanner.scan(vendorID: Self.vendorID, productIDs: Self.productIDs)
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
        RS3ReaperDevice(descriptor: descriptor, baudRate: baudRate, serial: makeSerial())
    }
}

final class RS3ReaperDevice: SerialLightGunDevice, LightGunDevice {
    init(descriptor: GunDeviceDescriptor, baudRate: Int, serial: SerialPortWriting) {
        super.init(
            descriptor: descriptor,
            capabilities: [.recoil, .ammoInRecoil, .slideControl, .rumble, .screenMode],
            baudRate: baudRate,
            serial: serial
        )
    }

    func perform(_ action: GunAction) throws {
        let command: RS3Command?
        switch action {
        case .enterControlMode: command = .enterExternalControl
        case .exitControlMode: command = .exitExternalControl
        case .recoil(let ammo):
            // RS3 fires recoil and sets LEDs in one command; without ammo
            // context show a full clip.
            command = .recoil(bullets: ammo ?? RecoilDefaults.clipSize)
        case .ledAmmo:
            // RS3 LEDs can only be set together with a recoil command
            // (Z1...Z5); sessions use `.ammoInRecoil` instead. No-op here.
            command = nil
        case .slideHold: command = .slideBack
        case .slideReturn: command = .slideReturn
        case .rumble: command = .rumble
        case .screen16x9: command = .screen16x9
        case .screen4x3: command = .screen4x3
        }
        if let command {
            try write(command.bytes)
        }
    }
}
