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
    /// The zip with the core, for one of our own builds.
    var release: PinnedDownload?
    /// The folder of libraries the core loads from beside it, which comes in
    /// the same zip.
    var librariesFolder: String?
    /// Nil for a core that only the user can bring: it runs once its file is
    /// in the cores folder, and is never offered for download.
    var source: LibretroCoreSource? = .libretro
    /// Its performance presets; nil when nothing in it is worth changing.
    var performance: PerformanceTuning?
    /// How its games run; nil when nothing can be said.
    var expectation: CoreExpectation?
    /// OmniEmu fetched this core from libretro before it had its own build,
    /// and left no note of that: a copy without one makes way for ours.
    var replacesLibretroBuild = false

    var fileName: String { "\(name)_libretro.dylib" }
}

private extension PinnedDownload {
    /// A core's zip in OmniEmu's releases. A new build is a new tag, as older
    /// copies of OmniEmu go on asking for the old one.
    static func core(_ name: String, build: Int, sha256: String, size: Int64) -> PinnedDownload {
        PinnedDownload(
            url: URL(string: "https://github.com/voidstarone/omniemu/releases/download/core-\(name)-\(build)/\(name)_libretro.zip")!,
            sha256: sha256, size: size
        )
    }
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
        ),
        expectation: .mature
    )
    /// Our build: ares for the Super Nintendo, Mega Drive and Mega CD, with
    /// the guns and multitaps it lacks. See Scripts/ares-core.
    static let ares = LibretroCoreID(
        name: "ares", displayName: "ares",
        credit: SoftwareCredit(
            authors: ["ares team", "Near"], license: "GPL-3.0-only", website: "https://ares-emu.net"
        ),
        release: .core("ares", build: 1, sha256: "8ea5bd20a516a497e02cdd9d2d54fd31367a520bf423e3f5fc539fcb2b4ce92c", size: 1405751),
        librariesFolder: "ares_libretro_libs",
        source: .omniEmu,
        expectation: .mature
    )
    static let gearsystem = LibretroCoreID(
        name: "gearsystem", displayName: "Gearsystem",
        credit: SoftwareCredit(authors: ["Ignacio Sanchez"], license: "GPL-3.0-or-later", website: "https://github.com/drhelius/Gearsystem"),
        expectation: .mature
    )
    static let gambatte = LibretroCoreID(
        name: "gambatte", displayName: "Gambatte",
        credit: SoftwareCredit(authors: ["Sinamas"], license: "GPL-2.0-only", website: "https://github.com/sinamas/gambatte"),
        expectation: .mature
    )
    /// Our build: both paks in the first controller, a GPU renderer that works
    /// on macOS, and no Angrylion, whose license forbids commercial use. See
    /// Scripts/n64-core. Intel Macs use libretro's, as ours is for Apple
    /// silicon only.
    static let mupen64PlusNext = LibretroCoreID(
        name: "mupen64plus_next", displayName: "Mupen64Plus-Next",
        credit: SoftwareCredit(
            authors: ["m4xw", "Hacktarux", "gonetz", "GLideN64 Contributors", "Mupen64Plus Team"],
            license: "GPL-2.0-only", website: "https://github.com/libretro/mupen64plus-libretro-nx"
        ),
        release: LibretroCoreSource.omniEmu == nil ? nil
            : .core("mupen64plus_next", build: 1, sha256: "cea112e305e19533db0751024cdec86b4b4b9270ec108cf320e3736e821cce6d", size: 1287038),
        source: .omniEmu ?? .libretro,
        performance: .mupen64PlusNext,
        expectation: CoreExpectation(level: .playable, demand: .heavy),
        replacesLibretroBuild: true
    )
    static let beetlePSX = LibretroCoreID(
        name: "mednafen_psx_hw", displayName: "Beetle PSX HW",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPLv2", website: mednafen),
        performance: .beetlePSX,
        expectation: .mature
    )
    static let beetleSaturn = LibretroCoreID(
        name: "mednafen_saturn", displayName: "Beetle Saturn",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPL-2.0-or-later", website: mednafen),
        performance: .beetleSaturn,
        expectation: CoreExpectation(level: .playable, demand: .heavy)
    )
    static let flycast = LibretroCoreID(
        name: "flycast", displayName: "Flycast",
        credit: SoftwareCredit(authors: ["flyinghead"], license: "GPLv2", website: "https://github.com/flyinghead/flycast"),
        performance: .flycast,
        expectation: CoreExpectation(level: .playable, demand: .light)
    )
    static let ppsspp = LibretroCoreID(
        name: "ppsspp", displayName: "PPSSPP",
        credit: SoftwareCredit(authors: ["Henrik Rydgård"], license: "GPLv2", website: "https://www.ppsspp.org"),
        supportFolder: "PPSSPP",
        performance: .ppsspp,
        expectation: CoreExpectation(level: .playable, demand: .light)
    )
    /// Our build: PCEE2 with the first GunCon, which Cocoto Funfair needs, and
    /// the EyeToy. See Scripts/pcee2-core. Intel Macs use libretro's, as ours is for Apple
    /// silicon only.
    static let pcee2 = LibretroCoreID(
        name: "pcee2", displayName: "PCEE2",
        credit: SoftwareCredit(
            authors: ["PCSX2 Team", "WizzardSK"], license: "GPLv3", website: "https://github.com/WizzardSK/pcee2-libretro"
        ),
        release: LibretroCoreSource.omniEmu == nil ? nil
            : .core("pcee2", build: 2, sha256: "62c31d6b9456ea29bda696a181823b5e784784a1985d8812da51a7ca3ae85a2b", size: 11929763),
        source: .omniEmu ?? .libretro,
        performance: .pcee2,
        expectation: CoreExpectation(level: .playable, demand: .heavy, list: .pcsx2),
        replacesLibretroBuild: true
    )
    /// Runs both the GameCube and the Wii.
    static let dolphin = LibretroCoreID(
        name: "dolphin", displayName: "Dolphin",
        credit: SoftwareCredit(authors: ["Team Dolphin"], license: "GPL-2.0-or-later", website: "https://dolphin-emu.org"),
        supportFolder: "dolphin-emu", supportArchive: "Dolphin",
        performance: .dolphin,
        expectation: CoreExpectation(level: .playable, demand: .heavy)
    )
    static let rpcs3 = LibretroCoreID(
        name: "rpcs3", displayName: "RPCS3",
        credit: SoftwareCredit(authors: ["RPCS3 Team", "WizzardSK"], license: "GPLv2", website: "https://rpcs3.net"),
        performance: .rpcs3,
        expectation: CoreExpectation(level: .flawed, demand: .extreme, list: .rpcs3)
    )
    /// Our build: shadPS4 in a process of its own, as it needs an Intel
    /// program's memory to itself, and a core that passes on what it draws
    /// and plays. See Scripts/ps4-core. Not offered for download: shadPS4
    /// holds FDK-AAC, whose license does not go with the GPL.
    static let shadPS4 = LibretroCoreID(
        name: "shadps4", displayName: "shadPS4",
        credit: SoftwareCredit(
            authors: ["shadPS4 Emulator Project"], license: "GPL-2.0-or-later",
            website: "https://github.com/shadps4-emu/shadPS4"
        ),
        librariesFolder: "shadps4_libretro_libs",
        source: nil,
        performance: .shadPS4,
        expectation: CoreExpectation(level: .flawed, demand: .extreme, list: .shadPS4)
    )
    /// Our build: Cemu in a process of its own, and a core that passes on what
    /// it draws and plays. See Scripts/cemu-core.
    static let cemu = LibretroCoreID(
        name: "cemu", displayName: "Cemu",
        credit: SoftwareCredit(authors: ["Team Cemu"], license: "MPL-2.0", website: "https://cemu.info"),
        release: .core("cemu", build: 1, sha256: "bf96340ecec78cc15be74afcdefbd591b49cf3623ca94d1ded283d705915501a", size: 22825777),
        librariesFolder: "cemu_libretro_libs",
        source: .omniEmu,
        expectation: CoreExpectation(level: .flawed, demand: .heavy, list: .cemu)
    )
    /// Our build: macXenos in a process of its own, as with `cemu`. See
    /// Scripts/xbox360-core.
    static let macXenos = LibretroCoreID(
        name: "macxenos", displayName: "macXenos",
        credit: SoftwareCredit(
            authors: ["bourbonicfisky", "Ben Vanik", "Xenia Canary Contributors"], license: "BSD-3-Clause",
            website: "https://github.com/bourbonicfisky/macXenos"
        ),
        release: .core("macxenos", build: 1, sha256: "da1ac7eec851f3db20fe2b6e0646fa30cca238b8d163e0395c0e25d5a32b8b9e", size: 8387807),
        librariesFolder: "macxenos_libretro_libs",
        source: .omniEmu,
        performance: .macXenos,
        expectation: CoreExpectation(level: .flawed, demand: .extreme, list: .xenia)
    )
    static let beetlePCEFast = LibretroCoreID(
        name: "mednafen_pce_fast", displayName: "Beetle PCE Fast",
        credit: SoftwareCredit(authors: ["Mednafen Team"], license: "GPLv2", website: mednafen),
        expectation: .mature
    )
    static let stella = LibretroCoreID(
        name: "stella", displayName: "Stella",
        credit: SoftwareCredit(
            authors: ["Stephen Anthony", "Bradford Mott", "Eckhard Stolberg", "Brian Watson"],
            license: "GPL-2.0-or-later", website: "https://stella-emu.github.io"
        ),
        expectation: .mature
    )
    static let a5200 = LibretroCoreID(
        name: "a5200", displayName: "a5200",
        credit: SoftwareCredit(
            authors: ["Petr Stehlik", "zx81", "Alekmaul", "wavemotion-dave"],
            license: "GPL-2.0-or-later", website: "https://github.com/libretro/a5200"
        ),
        expectation: .mature
    )
    static let handy = LibretroCoreID(
        name: "handy", displayName: "Handy",
        credit: SoftwareCredit(authors: ["K. Wilkins"], license: "Zlib", website: "https://github.com/libretro/libretro-handy"),
        expectation: .mature
    )
    static let proSystem = LibretroCoreID(
        name: "prosystem", displayName: "ProSystem",
        credit: SoftwareCredit(
            authors: ["Greg Stanton", "Brian Berlin", "Leonis", "Greg DeMent"],
            license: "GPL-2.0-or-later", website: "https://github.com/libretro/prosystem-libretro"
        ),
        expectation: .mature
    )
    #if OMNIEMU_PRIVATE
    /// Not for others: see LibretroSystem.neoGeoCore.
    static let finalBurnNeo = LibretroCoreID(
        name: "fbneo", displayName: "FinalBurn Neo",
        credit: SoftwareCredit(authors: ["Team FBNeo"], license: nonCommercial, website: "https://github.com/finalburnneo/FBNeo"),
        expectation: .mature
    )
    #endif
    static let mame = LibretroCoreID(
        name: "mame", displayName: "MAME",
        credit: SoftwareCredit(
            authors: ["MAMEdev", "MAME contributors"], license: "GPL-2.0-or-later", website: "https://www.mamedev.org"
        ),
        expectation: CoreExpectation(level: .playable, demand: .varied, list: .mame)
    )
    /// MAME with only Namco's System 23 boards, and the cable between two of
    /// them, which MAME itself lacks.
    static let namcoSystem23 = LibretroCoreID(
        name: "namcos23", displayName: "MAME (System 23)", credit: mame.credit,
        release: .core("namcos23", build: 1, sha256: "24eae0e5d192bd36a45500887ac2a4aec0322aee7111536a77c102a7e68f7ff3", size: 12421641),
        source: .omniEmu,
        expectation: CoreExpectation(level: .playable, demand: .heavy)
    )
    /// Our build: upstream's stops in the middle of games where macOS lacks
    /// what its OpenGL renderer asks for. See Scripts/xemu-core.
    static let xemu = LibretroCoreID(
        name: "xemu", displayName: "xemu", credit: xemuChihiro.credit,
        release: .core("xemu", build: 1, sha256: "66569d5b718cd9842b74441e7f51abcbc2182058ac87c1e05843dafebb2e8250", size: 11210199),
        librariesFolder: "xemu_libretro_libs",
        source: .omniEmu,
        performance: .xemu,
        expectation: CoreExpectation(level: .playable, demand: .heavy, list: .xemu)
    )
    /// The same for the arcade board made of an Xbox, with options that link
    /// two boards.
    static let xemuChihiro = LibretroCoreID(
        name: "xemu_chihiro", displayName: "xemu (Chihiro)",
        credit: SoftwareCredit(
            authors: ["xemu-project team", "Matt Borgerson", "Réda Chérif-Touil", "Zer0one"],
            license: "GPLv2", website: "https://github.com/Zer0one/xemu-libretro"
        ),
        release: .core("xemu_chihiro", build: 1, sha256: "931486dd9b3a4283bb53827889569bf15526c9ba6e0f0f27a8fa0ee09bd07568", size: 11376378),
        librariesFolder: "xemu_chihiro_libretro_libs",
        source: .omniEmu,
        performance: .xemuChihiro,
        expectation: CoreExpectation(level: .playable, demand: .heavy)
    )
    /// Runs the game's own DOS program from its zip or folder.
    static let dosboxPure = LibretroCoreID(
        name: "dosbox_pure", displayName: "DOSBox Pure",
        credit: SoftwareCredit(
            authors: ["Bernhard Schelling", "DOSBox Team"], license: "GPL-2.0-or-later",
            website: "https://codeberg.org/schelling/dosbox-pure"
        ),
        expectation: CoreExpectation(level: .playable, demand: .varied)
    )
    static let beetleNeoPop = LibretroCoreID(
        name: "mednafen_ngp", displayName: "Beetle NeoPop",
        credit: SoftwareCredit(authors: ["neopop_uk", "Mednafen Team"], license: "GPL-2.0-or-later", website: mednafen),
        expectation: .mature
    )
    static let mGBA = LibretroCoreID(
        name: "mgba", displayName: "mGBA",
        credit: SoftwareCredit(authors: ["endrift"], license: "MPL-2.0", website: "https://mgba.io"),
        expectation: .mature
    )
    static let melonDS = LibretroCoreID(
        name: "melondsds", displayName: "melonDS DS",
        credit: SoftwareCredit(
            authors: ["Jesse Talavera", "melonDS team"], license: "GPL-3.0-or-later", website: "https://github.com/JesseTG/melonds-ds"
        ),
        performance: .melonDS,
        expectation: CoreExpectation(level: .playable, demand: .light)
    )
}
