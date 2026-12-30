import Foundation
import PlayerControl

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
    /// Nil for a core that only the user can bring: it runs once its file is
    /// in the cores folder, and is never offered for download.
    var source: LibretroCoreSource? = .libretro
    /// Its performance presets; nil when nothing in it is worth changing.
    var performance: PerformanceTuning?

    var fileName: String { "\(name)_libretro.dylib" }
}

/// The cores the built-in player uses.
extension LibretroCoreID {
    #if OMNIEMU_PRIVATE
    private static let nonCommercial = String(localized: "Non-commercial use only")
    #endif
    private static let mednafen = "https://mednafen.github.io"

    static let nestopia = LibretroCoreID(
        name: "nestopia", displayName: "Nestopia",
        credit: SoftwareCredit(
            authors: ["Martin Freij", "R. Danbrook", "Rupert Carmichael"],
            license: "GPL-2.0-or-later", website: "https://gitlab.com/jgemu/nestopia"
        )
    )
    /// Our build: ares for the Super Nintendo, Mega Drive and Mega CD, with
    /// the guns and multitaps it lacks. See Scripts/ares-core.
    static let ares = LibretroCoreID(
        name: "ares", displayName: "ares",
        credit: SoftwareCredit(
            authors: ["ares team", "Near"], license: "GPL-3.0-only", website: "https://ares-emu.net"
        ),
        librariesFolder: "ares_libretro_libs",
        source: nil
    )
    static let gearsystem = LibretroCoreID(
        name: "gearsystem", displayName: "Gearsystem",
        credit: SoftwareCredit(authors: ["Ignacio Sanchez"], license: "GPL-3.0-or-later", website: "https://github.com/drhelius/Gearsystem")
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
        ),
        performance: .mupen64PlusNext
    )
    static let beetlePSX = LibretroCoreID(
        name: "mednafen_psx_hw", displayName: "Beetle PSX HW",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPLv2", website: mednafen),
        performance: .beetlePSX
    )
    static let beetleSaturn = LibretroCoreID(
        name: "mednafen_saturn", displayName: "Beetle Saturn",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPL-2.0-or-later", website: mednafen),
        performance: .beetleSaturn
    )
    static let flycast = LibretroCoreID(
        name: "flycast", displayName: "Flycast",
        credit: SoftwareCredit(authors: ["flyinghead"], license: "GPLv2", website: "https://github.com/flyinghead/flycast"),
        performance: .flycast
    )
    static let ppsspp = LibretroCoreID(
        name: "ppsspp", displayName: "PPSSPP",
        credit: SoftwareCredit(authors: ["Henrik Rydgård"], license: "GPLv2", website: "https://www.ppsspp.org"),
        supportFolder: "PPSSPP",
        performance: .ppsspp
    )
    static let pcee2 = LibretroCoreID(
        name: "pcee2", displayName: "PCEE2",
        credit: SoftwareCredit(
            authors: ["PCSX2 Team", "WizzardSK"], license: "GPLv3", website: "https://github.com/WizzardSK/pcee2-libretro"
        ),
        performance: .pcee2
    )
    /// Runs both the GameCube and the Wii.
    static let dolphin = LibretroCoreID(
        name: "dolphin", displayName: "Dolphin",
        credit: SoftwareCredit(authors: ["Team Dolphin"], license: "GPL-2.0-or-later", website: "https://dolphin-emu.org"),
        supportFolder: "dolphin-emu", supportArchive: "Dolphin",
        performance: .dolphin
    )
    static let rpcs3 = LibretroCoreID(
        name: "rpcs3", displayName: "RPCS3",
        credit: SoftwareCredit(authors: ["RPCS3 Team", "WizzardSK"], license: "GPLv2", website: "https://rpcs3.net"),
        performance: .rpcs3
    )
    /// Our build: shadPS4 in a process of its own, as it needs an Intel
    /// program's memory to itself, and a core that passes on what it draws
    /// and plays. See Scripts/ps4-core.
    static let shadPS4 = LibretroCoreID(
        name: "shadps4", displayName: "shadPS4",
        credit: SoftwareCredit(
            authors: ["shadPS4 Emulator Project"], license: "GPL-2.0-or-later",
            website: "https://github.com/shadps4-emu/shadPS4"
        ),
        archive: URL(string: "https://github.com/voidstarone/shadPS4/releases/download/omniemu1/shadps4_libretro.zip"),
        librariesFolder: "shadps4_libretro_libs",
        performance: .shadPS4
    )
    /// Our build: Cemu in a process of its own, and a core that passes on what
    /// it draws and plays. See Scripts/cemu-core.
    static let cemu = LibretroCoreID(
        name: "cemu", displayName: "Cemu",
        credit: SoftwareCredit(authors: ["Team Cemu"], license: "MPL-2.0", website: "https://cemu.info"),
        librariesFolder: "cemu_libretro_libs",
        source: nil
    )
    /// Our build: macXenos in a process of its own, as with `cemu`. See
    /// Scripts/xbox360-core.
    static let macXenos = LibretroCoreID(
        name: "macxenos", displayName: "macXenos",
        credit: SoftwareCredit(
            authors: ["bourbonicfisky", "Ben Vanik", "Xenia Canary Contributors"], license: "BSD-3-Clause",
            website: "https://github.com/bourbonicfisky/macXenos"
        ),
        librariesFolder: "macxenos_libretro_libs",
        source: nil,
        performance: .macXenos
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
    static let a5200 = LibretroCoreID(
        name: "a5200", displayName: "a5200",
        credit: SoftwareCredit(
            authors: ["Petr Stehlik", "zx81", "Alekmaul", "wavemotion-dave"],
            license: "GPL-2.0-or-later", website: "https://github.com/libretro/a5200"
        )
    )
    static let handy = LibretroCoreID(
        name: "handy", displayName: "Handy",
        credit: SoftwareCredit(authors: ["K. Wilkins"], license: "Zlib", website: "https://github.com/libretro/libretro-handy")
    )
    static let proSystem = LibretroCoreID(
        name: "prosystem", displayName: "ProSystem",
        credit: SoftwareCredit(
            authors: ["Greg Stanton", "Brian Berlin", "Leonis", "Greg DeMent"],
            license: "GPL-2.0-or-later", website: "https://github.com/libretro/prosystem-libretro"
        )
    )
    #if OMNIEMU_PRIVATE
    /// Not for others: see LibretroSystem.neoGeoCore.
    static let finalBurnNeo = LibretroCoreID(
        name: "fbneo", displayName: "FinalBurn Neo",
        credit: SoftwareCredit(authors: ["Team FBNeo"], license: nonCommercial, website: "https://github.com/finalburnneo/FBNeo")
    )
    #endif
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
    /// Our build: upstream's stops in the middle of games where macOS lacks
    /// what its OpenGL renderer asks for. See Scripts/xemu-core.
    static let xemu = LibretroCoreID(
        name: "xemu", displayName: "xemu", credit: xemuChihiro.credit,
        archive: URL(string: "https://github.com/voidstarone/xemu-libretro/releases/download/xbox-omniemu1/xemu_libretro.zip"),
        librariesFolder: "xemu_libretro_libs",
        performance: .xemu
    )
    /// The same for the arcade board made of an Xbox, with options that link
    /// two boards.
    static let xemuChihiro = LibretroCoreID(
        name: "xemu_chihiro", displayName: "xemu (Chihiro)",
        credit: SoftwareCredit(
            authors: ["xemu-project team", "Matt Borgerson", "Réda Chérif-Touil", "Zer0one"],
            license: "GPLv2", website: "https://github.com/Zer0one/xemu-libretro"
        ),
        archive: URL(string: "https://github.com/voidstarone/xemu-libretro/releases/download/chihiro-omniemu1/xemu_chihiro_libretro.zip"),
        librariesFolder: "xemu_chihiro_libretro_libs",
        performance: .xemuChihiro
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
