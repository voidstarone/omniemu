import Foundation
import GunCalibrationLib

/// Retro Shooter RS3 Reaper. Serial protocol (Retro Shooter manual §6):
/// 115200 8N1, two-character commands. "Z1"..."Z5" fire slide+recoil once
/// and set ammo LEDs in the same command; "Z0"/"Z6" hold/return the slide;
/// "ZZ" rumbles; "ZW"/"ZN" set screen mode.
final class RS3ReaperDriver: LightGunDriver {
    /// Retro Shooter RS3 Reaper gun (0x5740) and related devices (0x5741);
    /// the hub reports its own product id and must not be claimed as a gun.
    static let vendorID = 0x0483
    static let productIDs: Set<Int> = Set(GunModel.rs3ReaperPIDs.map(Int.init))

    private let scanner: PortScanning

    init(scanner: PortScanning = IOKitScannerImpl()) {
        self.scanner = scanner
    }

    var typeID: String { "rs3-reaper" }
    var displayName: String { "RS3 Reaper" }
    var baudRate: Int { 115200 }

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
        RS3ReaperDevice(descriptor: descriptor, baudRate: baudRate)
    }
}

final class RS3ReaperDevice: SerialLightGunDevice, LightGunDevice {
    init(descriptor: GunDeviceDescriptor, baudRate: Int, serial: SerialPortWriting = POSIXSerialPort()) {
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
