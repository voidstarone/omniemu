import Foundation

/// A console's light gun as its core knows it: what goes into which port,
/// and the core options that hide the crosshair, which real guns do not
/// need. Device ids come from each core's source.
struct LibretroLightGun: Equatable, Sendable {
    /// Libretro device id by port. Ports count from 0.
    let devices: [Int: Int]
    let options: [String: String]
    /// The player treats the NES Zapper specially: it has a trigger only.
    var isZapper = false
    /// The gun has no Start button; games take its B button for it.
    var startIsB = false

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
    /// The Master System takes it in the first port; the pad moves over.
    private static let phaser = LibretroLightGun(devices: [0: 260], options: [:])
    private static let genesisJustifiers = LibretroLightGun(devices: [1: 772], options: [:])

    /// The core's guns see light only in what its software renderer draws.
    private static let playStationOptions = [
        "beetle_psx_hw_gun_cursor": "off",
        "beetle_psx_hw_renderer": "software",
    ]
    private static let gunCon = LibretroLightGun(devices: [0: 260, 1: 260], options: playStationOptions, startIsB: true)
    private static let playStationJustifier = LibretroLightGun(devices: [0: 516, 1: 516], options: playStationOptions)
    private static let stunner = LibretroLightGun(
        devices: [0: 516, 1: 516],
        options: ["beetle_saturn_virtuagun_crosshair": "Off", "beetle_saturn_virtuagun_input": "Lightgun"]
    )
    private static let dreamcastGun = LibretroLightGun(devices: [0: 4, 1: 4], options: [:])

    /// The gun `title` was made for; nil on consoles without one. Konami's
    /// games take only its own Justifier.
    static func gun(consoleKey: String, title: String) -> LibretroLightGun? {
        let isKonami = title.localizedCaseInsensitiveContains("lethal enforcers")
        switch consoleKey {
        case "nes": return zapper
        case "snes": return isKonami ? snesJustifiers : superScope
        case "genesis": return isKonami ? genesisJustifiers : menacer
        case "segacd": return isKonami || title.localizedCaseInsensitiveContains("snatcher") ? genesisJustifiers : menacer
        case "sms": return phaser
        case "psx": return takesOnlyJustifier(title) ? playStationJustifier : gunCon
        case "saturn": return stunner
        case "dreamcast": return dreamcastGun
        default: return nil
        }
    }

    /// PlayStation games that do not know Namco's GunCon.
    private static func takesOnlyJustifier(_ title: String) -> Bool {
        // The sequel, unlike the first trilogy, takes a GunCon.
        guard !title.localizedCaseInsensitiveContains("die hard trilogy 2") else { return false }
        return ["lethal enforcers", "die hard trilogy", "area 51", "crypt killer", "horned owl"]
            .contains { title.localizedCaseInsensitiveContains($0) }
    }

    /// The player's flags for the gun itself; its ports and options join
    /// the console's in `portArguments`.
    var arguments: [String] {
        ["--guns"] + (isZapper ? ["--zapper"] : []) + (startIsB ? ["--gun-start-is-b"] : [])
    }

    static func portArguments(devices: [Int: Int], options: [String: String]) -> [String] {
        devices.sorted { $0.key < $1.key }.flatMap { ["--device", "\($0.key)=\($0.value)"] }
            + options.sorted { $0.key < $1.key }.flatMap { ["--option", "\($0.key)=\($0.value)"] }
    }
}
