import Foundation

/// A console's light gun as its core knows it: what goes into which port,
/// and the core options that hide the crosshair, which real guns do not
/// need. Device ids come from each core's source.
struct LibretroLightGun: Equatable, Sendable {
    /// Libretro device id by port. Ports count from 0; guns go in port 1.
    let devices: [Int: Int]
    let options: [String: String]
    /// The player treats the NES Zapper specially: it has a trigger only.
    var isZapper = false

    private static let zapper = LibretroLightGun(
        devices: [1: 262],
        options: ["nestopia_show_crosshair": "disabled"],
        isZapper: true
    )
    private static let superScope = LibretroLightGun(
        devices: [1: 260],
        options: ["snes9x_superscope_crosshair": "0"]
    )
    /// The second Justifier plugs into the first, which Snes9x calls port 2.
    private static let snesJustifiers = LibretroLightGun(
        devices: [1: 516, 2: 772],
        options: ["snes9x_justifier1_crosshair": "0", "snes9x_justifier2_crosshair": "0"]
    )
    private static let menacer = LibretroLightGun(devices: [1: 516], options: [:])
    private static let genesisJustifiers = LibretroLightGun(devices: [1: 772], options: [:])

    /// The gun `title` was made for; nil on consoles without one. Konami's
    /// games take only its own Justifier.
    static func gun(consoleKey: String, title: String) -> LibretroLightGun? {
        let isKonami = title.localizedCaseInsensitiveContains("lethal enforcers")
        switch consoleKey {
        case "nes": return zapper
        case "snes": return isKonami ? snesJustifiers : superScope
        case "genesis": return isKonami ? genesisJustifiers : menacer
        default: return nil
        }
    }

    var arguments: [String] {
        ["--guns"]
            + (isZapper ? ["--zapper"] : [])
            + devices.sorted { $0.key < $1.key }.flatMap { ["--device", "\($0.key)=\($0.value)"] }
            + options.sorted { $0.key < $1.key }.flatMap { ["--option", "\($0.key)=\($0.value)"] }
    }
}
