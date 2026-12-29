import Foundation

/// Retro Shooter Pistol / MX24 via the hub serial port (Retro Shooter
/// manual §5.2.4). Commands are two characters:
/// - "0E" (1P) / "aF" (2P): vibrate once AND enter external control mode —
///   doubles as the recoil command
/// - "0A" (1P) / "aB" (2P): exit external control mode
/// - "0C": exit for both players
///
/// The hub does not expose a stable VID/PID publicly, so detection is
/// config-driven (pinned `driver` + serial path in the recoil config).
final class RetroShooterPistolDriver: LightGunDriver {
    private let makeSerial: () -> SerialPortWriting

    init(makeSerial: @escaping () -> SerialPortWriting) {
        self.makeSerial = makeSerial
    }

    var typeID: String { "retroshooter-pistol" }
    var displayName: String { "Retro Shooter Pistol/MX24" }
    var baudRate: Int { 115200 }

    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor] {
        [] // hub protocol: no reliable VID/PID; use config pinning
    }

    func makeDevice(descriptor: GunDeviceDescriptor) -> LightGunDevice {
        RetroShooterPistolDevice(descriptor: descriptor, baudRate: baudRate, serial: makeSerial())
    }
}

final class RetroShooterPistolDevice: SerialLightGunDevice, LightGunDevice {
    init(descriptor: GunDeviceDescriptor, baudRate: Int, serial: SerialPortWriting) {
        super.init(
            descriptor: descriptor,
            capabilities: [.recoil],
            baudRate: baudRate,
            serial: serial
        )
    }

    func perform(_ action: GunAction) throws {
        // Player 2 commands; every other slot uses the player 1 commands.
        let isSecondPlayer = descriptor.playerIndex == 2
        let text: String?
        switch action {
        case .enterControlMode:
            text = nil // "0E"/"aF" both enters mode and fires; sent on first recoil
        case .exitControlMode:
            text = isSecondPlayer ? "aB" : "0A"
        case .recoil:
            text = isSecondPlayer ? "aF" : "0E"
        case .ledAmmo, .rumble, .slideHold, .slideReturn, .screen16x9, .screen4x3:
            text = nil
        }
        if let text {
            try write(text)
        }
    }
}
