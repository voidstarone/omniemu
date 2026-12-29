import Foundation

/// A libretro core as libretro's build server names it.
struct LibretroCoreID: Hashable, Sendable {
    /// "nestopia" for nestopia_libretro.dylib.
    let name: String
    let displayName: String
    /// Required, so no core is offered without naming its makers.
    let credit: SoftwareCredit
    /// The folder of support files the core needs in the system folder.
    var supportFolder: String?
    /// The build server's zip with that folder; nil when named the same.
    var supportArchive: String?
    /// The zip with the core, for one the build server does not have.
    var archive: URL?
    /// The folder of libraries the core loads from beside it, which comes in
    /// the same zip.
    var librariesFolder: String?

    var fileName: String { "\(name)_libretro.dylib" }
}

/// The cores the built-in player uses.
extension LibretroCoreID {
    private static let nonCommercial = String(localized: "Non-commercial use only")
    private static let mednafen = "https://mednafen.github.io"

    static let nestopia = LibretroCoreID(
        name: "nestopia", displayName: "Nestopia",
        credit: SoftwareCredit(
            authors: ["Martin Freij", "R. Danbrook", "Rupert Carmichael"],
            license: "GPL-2.0-or-later", website: "https://gitlab.com/jgemu/nestopia"
        )
    )
    static let snes9x = LibretroCoreID(
        name: "snes9x", displayName: "Snes9x",
        credit: SoftwareCredit(authors: ["Snes9x Team"], license: nonCommercial, website: "https://www.snes9x.com")
    )
    static let genesisPlusGX = LibretroCoreID(
        name: "genesis_plus_gx", displayName: "Genesis Plus GX",
        credit: SoftwareCredit(
            authors: ["Charles McDonald", "Eke-Eke"],
            license: nonCommercial, website: "https://github.com/ekeeke/Genesis-Plus-GX"
        )
    )
    static let gambatte = LibretroCoreID(
        name: "gambatte", displayName: "Gambatte",
        credit: SoftwareCredit(authors: ["Sinamas"], license: "GPL-2.0-only", website: "https://github.com/sinamas/gambatte")
    )
    static let mupen64PlusNext = LibretroCoreID(
        name: "mupen64plus_next", displayName: "Mupen64Plus-Next",
        credit: SoftwareCredit(
            authors: ["m4xw", "Hacktarux", "gonetz", "GLideN64 Contributors", "Mupen64Plus Team"],
            license: "GPLv2", website: "https://github.com/libretro/mupen64plus-libretro-nx"
        )
    )
    static let beetlePSX = LibretroCoreID(
        name: "mednafen_psx_hw", displayName: "Beetle PSX HW",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPLv2", website: mednafen)
    )
    static let beetleSaturn = LibretroCoreID(
        name: "mednafen_saturn", displayName: "Beetle Saturn",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPL-2.0-or-later", website: mednafen)
    )
    static let flycast = LibretroCoreID(
        name: "flycast", displayName: "Flycast",
        credit: SoftwareCredit(authors: ["flyinghead"], license: "GPLv2", website: "https://github.com/flyinghead/flycast")
    )
    static let ppsspp = LibretroCoreID(
        name: "ppsspp", displayName: "PPSSPP",
        credit: SoftwareCredit(authors: ["Henrik Rydgård"], license: "GPLv2", website: "https://www.ppsspp.org"),
        supportFolder: "PPSSPP"
    )
    static let pcee2 = LibretroCoreID(
        name: "pcee2", displayName: "PCEE2",
        credit: SoftwareCredit(
            authors: ["PCSX2 Team", "WizzardSK"], license: "GPLv3", website: "https://github.com/WizzardSK/pcee2-libretro"
        )
    )
    /// Runs both the GameCube and the Wii.
    static let dolphin = LibretroCoreID(
        name: "dolphin", displayName: "Dolphin",
        credit: SoftwareCredit(authors: ["Team Dolphin"], license: "GPL-2.0-or-later", website: "https://dolphin-emu.org"),
        supportFolder: "dolphin-emu", supportArchive: "Dolphin"
    )
    static let rpcs3 = LibretroCoreID(
        name: "rpcs3", displayName: "RPCS3",
        credit: SoftwareCredit(authors: ["RPCS3 Team", "WizzardSK"], license: "GPLv2", website: "https://rpcs3.net")
    )
    static let beetlePCEFast = LibretroCoreID(
        name: "mednafen_pce_fast", displayName: "Beetle PCE Fast",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPLv2", website: mednafen)
    )
    static let stella = LibretroCoreID(
        name: "stella", displayName: "Stella",
        credit: SoftwareCredit(
            authors: ["Stephen Anthony", "Bradford Mott", "Eckhard Stolberg", "Brian Watson"],
            license: "GPL-2.0-or-later", website: "https://stella-emu.github.io"
        )
    )
    static let proSystem = LibretroCoreID(
        name: "prosystem", displayName: "ProSystem",
        credit: SoftwareCredit(
            authors: ["Greg Stanton", "Brian Berlin", "Leonis", "Greg DeMent"],
            license: "GPL-2.0-or-later", website: "https://github.com/libretro/prosystem-libretro"
        )
    )
    static let finalBurnNeo = LibretroCoreID(
        name: "fbneo", displayName: "FinalBurn Neo",
        credit: SoftwareCredit(authors: ["Team FBNeo"], license: nonCommercial, website: "https://github.com/finalburnneo/FBNeo")
    )
    static let mame = LibretroCoreID(
        name: "mame", displayName: "MAME",
        credit: SoftwareCredit(
            authors: ["MAMEdev", "MAME contributors"], license: "GPL-2.0-or-later", website: "https://www.mamedev.org"
        )
    )
    /// MAME with only Namco's System 23 boards, and the cable between two of
    /// them, which MAME itself lacks.
    static let namcoSystem23 = LibretroCoreID(
        name: "namcos23", displayName: "MAME (System 23)", credit: mame.credit,
        archive: URL(string: "https://github.com/voidstarone/mame/releases/download/namcos23-omniemu1/namcos23_libretro.dylib.zip")
    )
    /// The Xbox emulator, for the arcade board made of one. Our build, whose
    /// options link two boards.
    static let xemuChihiro = LibretroCoreID(
        name: "xemu_chihiro", displayName: "xemu (Chihiro)",
        credit: SoftwareCredit(
            authors: ["xemu-project team", "Matt Borgerson", "Réda Chérif-Touil", "Zer0one"],
            license: "GPLv2", website: "https://github.com/Zer0one/xemu-libretro"
        ),
        archive: URL(string: "https://github.com/voidstarone/xemu-libretro/releases/download/chihiro-omniemu1/xemu_chihiro_libretro.zip"),
        librariesFolder: "xemu_chihiro_libretro_libs"
    )
    /// Runs the game's own DOS program from its zip or folder.
    static let dosboxPure = LibretroCoreID(
        name: "dosbox_pure", displayName: "DOSBox Pure",
        credit: SoftwareCredit(
            authors: ["Bernhard Schelling", "DOSBox Team"], license: "GPL-2.0-or-later",
            website: "https://codeberg.org/schelling/dosbox-pure"
        )
    )
    static let beetleNeoPop = LibretroCoreID(
        name: "mednafen_ngp", displayName: "Beetle NeoPop",
        credit: SoftwareCredit(authors: ["neopop_uk", "Mednafen Team"], license: "GPL-2.0-or-later", website: mednafen)
    )
    static let mGBA = LibretroCoreID(
        name: "mgba", displayName: "mGBA",
        credit: SoftwareCredit(authors: ["endrift"], license: "MPL-2.0", website: "https://mgba.io")
    )
}
