import AppKit
import GunCalibrationLib

/// Per-player look of the calibration screen, in Time Crisis colours:
/// player 1 pink, player 2 blue. The player comes from the gun's USB
/// identity (`GunModel.productPlayer`), the same rule the driver, LEDs and
/// emulator configs use.
struct PlayerTheme {
    let player: Int?
    let title: String
    let color: NSColor

    static let player1 = PlayerTheme(player: 1, title: String(localized: "PLAYER 1"), color: NSColor(srgbRed: 1.0, green: 0.22, blue: 0.62, alpha: 1))
    static let player2 = PlayerTheme(player: 2, title: String(localized: "PLAYER 2"), color: NSColor(srgbRed: 0.16, green: 0.55, blue: 1.0, alpha: 1))

    static func forGun(pid: Int32, fallbackTitle: String) -> PlayerTheme {
        switch GunModel.productPlayer(pid: pid) {
        case 1?: return player1
        case 2?: return player2
        default: return PlayerTheme(player: nil, title: fallbackTitle.uppercased(), color: .white)
        }
    }
}
