import Foundation

/// The stable ids of the emulator backends OmniEmu knows. They are the
/// persisted `EmulatorConfig.id` values (and the keys of per-backend
/// tables such as `ReaperControlBinding.targets`), so the strings must
/// never change; public APIs stay `String`-typed and these constants are
/// the one place the spellings live.
enum BackendID {
    static let mame = "mame"
    static let pcsx2 = "pcsx2"
    static let duckStation = "duckstation"
    static let rpcs3 = "rpcs3"
    static let retroArch = "retroarch"
    static let dosboxStaging = "dosbox-staging"
    static let dolphin = "dolphin"
    static let macXenos = "macxenos"
    static let cemu = "cemu"
    static let libretro = "libretro"
}
