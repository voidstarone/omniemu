import Foundation

/// The Sinden mode master switch, shared by the Game menu and cabinet mode.
enum SindenModeToggle {
    /// Returns the config with the mode flipped. A nil config means the
    /// mode is off, so the first toggle turns it on; other settings
    /// (border thickness) are kept.
    static func toggled(_ existing: SindenBorderConfig?) -> SindenBorderConfig {
        var sinden = existing ?? SindenBorderConfig(enabled: false)
        sinden.enabled.toggle()
        return sinden
    }

    /// Whether the mode is on; a nil config means off.
    static func isEnabled(_ existing: SindenBorderConfig?) -> Bool {
        existing?.enabled ?? false
    }
}
