import Foundation

/// Serial commands understood by the Retro Shooter RS3 Reaper in external
/// control mode. Every command is exactly two ASCII characters, sent over
/// the gun's USB serial port (115200 8N1, no terminator).
///
/// Protocol (Retro Shooter User Manual, section 6):
/// - "ZS" enters external control mode, "ZX" leaves it.
/// - "Z1"..."Z5" fire the slide + recoil once and light the side LEDs to
///   the given bullet count.
/// - "Z0" holds the slide back (reload state, auto-returns after 10 s),
///   "Z6" returns the slide and resets LEDs to full.
/// - "ZZ" spins the rumble motor once (damage feedback).
///
/// NOTE (possible future work): the manual also defines "ZJ" (switch the
/// gun to joystick/gamepad mode) and "ZM" (switch back to mouse +
/// keyboard), plus "ZR" (LED auto control). The Reaper's mode switch is
/// otherwise manual (hold start + stick right 3 s) and is NOT remembered
/// across power cycles, so RecoilSession could send ZJ when launching
/// NES-style games and ZM after — enabling the gun as an NES pad
/// automatically. Not implemented yet; the gun-mode state is per device,
/// so a session would need to track and restore it.
enum RS3Command: Equatable, Sendable {
    /// "ZS" — enter external control mode (serial commands take over).
    case enterExternalControl
    /// "ZX" — exit external control mode, gun returns to self-control.
    case exitExternalControl
    /// "Z1"..."Z5" — slide + recoil fire once, side LEDs show bullet count.
    case recoil(bullets: Int)
    /// "Z0" — slide back and hold (reload state, auto-returns after 10 s).
    case slideBack
    /// "Z6" — slide returns to standard position, LEDs full.
    case slideReturn
    /// "ZZ" — rumble motor rotates once (damage feedback).
    case rumble
    /// "ZW" — 16:9 screen mode.
    case screen16x9
    /// "ZN" — 4:3 screen mode.
    case screen4x3

    /// Raw two-byte serial payload.
    var bytes: [UInt8] {
        switch self {
        case .enterExternalControl: return Self.ascii("ZS")
        case .exitExternalControl: return Self.ascii("ZX")
        case .recoil(let bullets): return Self.ascii("Z\(min(max(bullets, 1), 5))")
        case .slideBack: return Self.ascii("Z0")
        case .slideReturn: return Self.ascii("Z6")
        case .rumble: return Self.ascii("ZZ")
        case .screen16x9: return Self.ascii("ZW")
        case .screen4x3: return Self.ascii("ZN")
        }
    }

    private static func ascii(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }
}
