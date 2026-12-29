import Foundation
import PlayerControl

/// A console the built-in player runs: its core, its file types and how
/// the core is set up for it.
struct LibretroSystem: Equatable, Sendable {
    let console: ConsoleCatalog.Console
    let core: LibretroCoreID
    let extensions: Set<String>
    /// Folder names collections use for the console's games. Disc images
    /// look alike from outside, so for them the folder decides.
    var folderNames: Set<String> = []
    /// Games are zips of the board's ROM chips, which the core reads whole.
    /// Nothing in them tells the console, so the folder decides.
    var usesROMSets = false
    /// Games are zips or folders of files, which the core takes whole. Nothing
    /// in them tells the console, so the folder they are in decides.
    var takesWholeFolders = false
    /// What the player has to make for the core to open a game; nil when the
    /// core opens it by itself.
    var launchFiles: LaunchFileKind?
    /// What the Mac's keyboard and mouse are to the games.
    var keyboard = KeyboardRole.gamepad
    /// How the core starts the console's games by set name; nil for one that
    /// opens files.
    var arcade: ArcadeTraits?
    /// Saves may be shorter than the core announces at first.
    var hasShortSaves = false
    /// What is plugged into the console, libretro device id by port.
    var devices: [Int: Int] = [:]
    /// What gives players 3 and up a place, for cores that do not see to it
    /// themselves. They number the players in order.
    var multitaps: [MultitapPlug] = []
    /// Libretro device id by `ConsoleControllerCatalog` key, for consoles
    /// whose players choose what they hold.
    var controllers: [String: Int] = [:]
    /// Core options that differ from the core's defaults.
    var options: [String: String] = [:]
    /// When the core can save the running game's state.
    var states = StateSupport.always
    /// How the core is told a computer's speed; nil for a console.
    var speedControl: SpeedControl?
    /// What the core opens in games that are folders; the first one found.
    var entryFiles: [String] = []
    /// The console's own BIOS files, by region; one of them is enough.
    var firmware: [LibretroFirmware] = []
    /// Where other emulators keep the same BIOS files.
    var firmwareFolders: [String] = []
    /// Tells the user what to provide, where a list of files would not.
    var firmwareHint: String?
    /// Address of a page on how to get the files: from one's own console,
    /// or from its maker. Never one that hands out copies.
    var firmwareGuide: String?
    /// The console's maker lets everyone download the files.
    var isFirmwareFreeFromMaker = false

    /// A core that is a whole arcade: it finds a game by its set's name in
    /// folders, tells itself which sets are games, and has coin slots.
    struct ArcadeTraits: Equatable, Sendable {
        /// Other consoles whose BIOS sets its games need as well.
        let supportConsoleKeys: [String]
    }

    /// Players whose choice of controller counts: as many as a Wii has.
    static let choosingPlayers = 4

    /// Whether a file beside the games goes by a BIOS file's name.
    func isFirmware(_ file: URL) -> Bool {
        firmware.contains { ($0.fileName as NSString).lastPathComponent == file.lastPathComponent.lowercased() }
    }

    private static let dolphinOptions = ["dolphin_efb_scale": "3", "dolphin_osd_enabled": "disabled"]

    /// Sega's multitap, with six-button pads. The first leaves the second port
    /// to the fifth player.
    private static let teamPlayers = [
        MultitapPlug(firstPlayer: 3, devices: [0: 0x701]), MultitapPlug(firstPlayer: 6, devices: [1: 0x701]),
    ]

    /// The consoles whose cores are small and fetched during setup.
    static let standard: [LibretroSystem] = [
        make("nes", .nestopia, ["nes", "unf", "unif"]),
        make("snes", .snes9x, ["sfc", "smc"]) {
            // Games look for it in the second port.
            $0.multitaps = [MultitapPlug(firstPlayer: 3, devices: [1: 0x101])]
        },
        // .bin is left out: it is mostly disc tracks.
        make("genesis", .genesisPlusGX, ["md", "gen", "smd"]) { $0.multitaps = teamPlayers },
        make("gb", .gambatte, ["gb"]),
        make("gbc", .gambatte, ["gbc"]),
    ].compactMap { $0 }

    /// Consoles whose cores are fetched once there are games for them: some
    /// are large, and few people play them all.
    static let onDemand: [LibretroSystem] = [
        // The core's GPU renderer draws nothing on macOS; Angrylion draws
        // on the CPU, exactly as the console did.
        make("n64", .mupen64PlusNext, ["n64", "z64", "v64"]) {
            $0.folderNames = ["n64", "nintendo64"]
            $0.options = ["mupen64plus-rdp-plugin": "angrylion", "mupen64plus-rsp-plugin": "cxd4"]
        },
        // SwanStation is faster but aims both guns at one spot.
        make("psx", .beetlePSX, ["cue", "chd", "pbp"]) {
            $0.folderNames = ["psx", "ps1", "playstation", "playstation1", "sonyplaystation"]
            // DualShocks that start digital, as real ones do; games that
            // read the sticks turn them on.
            $0.devices = [0: 517, 1: 517]
            $0.options = ["beetle_psx_hw_analog_toggle": "enabled"]
            $0.multitaps = [
                MultitapPlug(
                    firstPlayer: 3, devices: [2: 517, 3: 517, 4: 517], options: ["beetle_psx_hw_enable_multitap_port1": "enabled"]
                ),
                MultitapPlug(
                    firstPlayer: 6, devices: [5: 517, 6: 517, 7: 517], options: ["beetle_psx_hw_enable_multitap_port2": "enabled"]
                ),
            ]
            $0.firmwareGuide = "https://retrohandheldhq.com/posts/ps1-bios/"
            $0.firmware = [
                LibretroFirmware(fileName: "scph5500.bin", md5: "8dd7d5296a650fac7319bce665a6a53c", region: String(localized: "Japan"), regions: [.japan]),
                LibretroFirmware(fileName: "scph5501.bin", md5: "490f666e1afb15b7362b406ed1cea246", region: String(localized: "USA"), regions: [.usa]),
                LibretroFirmware(fileName: "scph5502.bin", md5: "32736f17079d0b2b7024407c39bd3050", region: String(localized: "Europe"), regions: [.europe]),
            ]
            $0.firmwareFolders = ["~/Library/Application Support/DuckStation/bios"]
        },
        make("saturn", .beetleSaturn, ["cue", "chd"]) {
            $0.folderNames = ["saturn", "segasaturn"]
            // Six players on each.
            $0.multitaps = [
                MultitapPlug(firstPlayer: 3, options: ["beetle_saturn_multitap_port1": "enabled"]),
                MultitapPlug(firstPlayer: 8, options: ["beetle_saturn_multitap_port2": "enabled"]),
            ]
            $0.firmwareGuide = "https://retrohandheldhq.com/posts/sega-saturn-bios/"
            $0.firmware = [
                LibretroFirmware(fileName: "sega_101.bin", md5: "85ec9ca47d8f6807718151cbcca8b964", region: String(localized: "Japan"), regions: [.japan]),
                LibretroFirmware(fileName: "mpr-17933.bin", md5: "3240872c70984b6cbfda1586cab68dbe", region: String(localized: "USA and Europe"), regions: [.usa, .europe]),
            ]
        },
        make("dreamcast", .flycast, ["gdi", "cdi", "chd"]) {
            $0.folderNames = ["dreamcast", "segadreamcast"]
            // Flycast leaves the ports empty until told.
            $0.devices = [0: 1, 1: 1, 2: 1, 3: 1]
            // A memory card per game never fills up.
            $0.options = ["reicast_per_content_vmus": "All VMUs"]
        },
        make("psp", .ppsspp, ["iso", "cso", "pbp", "chd"]) {
            $0.folderNames = ["psp", "playstationportable", "sonypsp"]
        },
        make("ps2", .pcee2, ["iso", "chd", "cso", "zso", "cue"]) {
            $0.folderNames = ["ps2", "playstation2", "sonyplaystation2"]
            $0.options = [
                // The core's usual choice, Vulkan, needs a library macOS lacks.
                "pcsx2_renderer": "metal",
                "pcsx2_upscale_multiplier": "3",
                "pcsx2_osd_messages": "disabled",
            ]
            $0.multitaps = [
                MultitapPlug(firstPlayer: 3, options: ["pcsx2_multitap": "port1"]),
                MultitapPlug(firstPlayer: 6, options: ["pcsx2_multitap": "both"]),
            ]
            $0.firmwareGuide = "https://pcsx2.net/docs/setup/bios/"
            $0.firmware = [
                LibretroFirmware(fileName: "pcsx2/bios/scph39001.bin", md5: "d5ce2c7d119f563ce04bc04dbc3a323e", size: 4 << 20),
                // Any other version does as well.
                LibretroFirmware(fileName: "pcsx2/bios/ps2.bin", containing: "ROMVER", size: 4 << 20),
            ]
            $0.firmwareFolders = ["~/Library/Application Support/PCSX2/bios"]
        },
        make("gamecube", .dolphin, ["iso", "gcm", "rvz", "gcz", "ciso"]) {
            $0.folderNames = ["gamecube", "nintendogamecube", "ngc", "gc"]
            $0.options = dolphinOptions
        },
        make("wii", .dolphin, ["iso", "wbfs", "rvz", "wia", "gcz", "ciso", "wad"]) {
            $0.folderNames = ["wii", "nintendowii"]
            $0.options = dolphinOptions.merging(LibretroDolphinPads.wiiOptions) { $1 }
            $0.controllers = [
                "wii": 769,
                ConsoleControllerCatalog.sidewaysWiiRemoteKey: 513,
                ConsoleControllerCatalog.wiiRemoteKey: 1,
                ConsoleControllerCatalog.classicWiiKey: 1025,
                ConsoleControllerCatalog.gameCubeOnWiiKey: 1537,
            ]
        },
        make("ps3", .rpcs3, ["iso"]) {
            $0.folderNames = ["ps3", "playstation3", "sonyplaystation3"]
            $0.states = .never
            $0.entryFiles = [
                "PS3_DISC.SFB", "PS3_GAME/PARAM.SFO", "PARAM.SFO", "PS3_GAME/USRDIR/EBOOT.BIN", "USRDIR/EBOOT.BIN", "EBOOT.BIN",
            ]
            // What RPCS3 made of the system software, or the software as
            // Sony hands it out, which the core then unpacks itself.
            $0.isFirmwareFreeFromMaker = true
            $0.firmwareGuide = "https://www.playstation.com/en-us/support/hardware/ps3/system-software/"
            $0.firmware = [
                LibretroFirmware(folderName: "rpcs3/dev_flash", member: "sys/external/liblv2.sprx"),
                LibretroFirmware(fileName: "rpcs3/PS3UPDAT.PUP", startingWith: "SCEUF"),
            ]
            $0.firmwareFolders = ["~/Library/Application Support/rpcs3"]
            $0.firmwareHint = String(localized: "You need the PlayStation 3 system software, a file called PS3UPDAT.PUP. If RPCS3 has it installed, OmniEmu copies it from there.")
        },
        make("pce", .beetlePCEFast, ["pce"]),
        make("a2600", .stella, ["a26"]),
        make("a7800", .proSystem, ["a78"]),
        make("neogeo", .finalBurnNeo, []) {
            $0.folderNames = ["neogeo", "snkneogeo", "neogeoaes", "neogeomvs", "aes", "mvs"]
            $0.usesROMSets = true
            $0.firmwareGuide = "https://retrohandheldhq.com/posts/neo-geo-bios/"
            $0.firmware = [LibretroFirmware(fileName: "fbneo/neogeo.zip", archiveContaining: "sm1.sm1")]
        },
        make(MAMELauncher.arcadeConsoleKey, .mame, []) {
            $0.folderNames = ["arcade", "mame"]
            $0.usesROMSets = true
            $0.arcade = ArcadeTraits(supportConsoleKeys: ["neogeo"])
            $0.options = [
                // Its settings are in a file OmniEmu writes for the launch.
                "mame_read_config": "enabled",
                "mame_mame_paths_enable": "enabled",
                // The player does not turn pictures, so MAME must.
                "mame_rotation_mode": "internal",
            ]
        },
        make(DOSGameScannerImpl.console.key, .dosboxPure, []) {
            $0.folderNames = ["dos", "msdos", "ibmpc"]
            $0.takesWholeFolders = true
            $0.launchFiles = .dosDrive
            $0.keyboard = .computer
            $0.states = .whilePlaying
            $0.speedControl = .dosBoxPure
            $0.options = [
                // Leave a moment to read what a game says at the end.
                "dosbox_pure_menu_time": "3",
                "dosbox_pure_aspect_correction": "true",
                // 3dfx cards drawn without the GPU, which the core would ask for.
                "dosbox_pure_voodoo_perf": "1",
            ]
        },
        make("ngp", .beetleNeoPop, ["ngp"]),
        make("ngpc", .beetleNeoPop, ["ngc"]),
        make("gba", .mGBA, ["gba"]) {
            $0.folderNames = ["gba", "gameboyadvance"]
            $0.hasShortSaves = true
        },
        make("sms", .genesisPlusGX, ["sms"]) {
            $0.folderNames = ["sms", "mastersystem", "segamastersystem"]
        },
        make("gamegear", .genesisPlusGX, ["gg"]) {
            $0.folderNames = ["gamegear", "segagamegear", "gg"]
        },
        make("sg1000", .genesisPlusGX, ["sg"]) {
            $0.folderNames = ["sg1000", "segasg1000"]
        },
        make("segacd", .genesisPlusGX, ["cue", "chd", "iso"]) {
            $0.folderNames = ["segacd", "megacd", "segamegacd", "segacdmegacd", "megacdsegacd"]
            $0.multitaps = teamPlayers
            // The console's own memory holds only a few games' saves.
            $0.options = ["genesis_plus_gx_system_bram": "per game", "genesis_plus_gx_cart_bram": "per game"]
            $0.firmwareGuide = "https://retrohandheldhq.com/posts/sega-cd-bios/"
            $0.firmware = [
                ("bios_CD_U.bin", "2efd74e3232ff260e371b99f84024f7f", "USA", GameRegion.usa),
                ("bios_CD_U.bin", "854b9150240a198070150e4566ae1290", "USA", .usa),
                ("bios_CD_E.bin", "e66fa1dc5820d254611fdcdba0662372", "Europe", .europe),
                ("bios_CD_J.bin", "278a9397d192149e84e820ac621a8edd", "Japan", .japan),
            ].map { LibretroFirmware(fileName: $0.0, md5: $0.1, size: 128 * 1024, region: $0.2, regions: [$0.3]) }
        },
    ].compactMap { $0 }

    /// Console titles come from the catalog, so every backend's games
    /// land in the same sidebar row.
    private static func make(
        _ consoleKey: String,
        _ core: LibretroCoreID,
        _ extensions: Set<String>,
        setUp: (inout LibretroSystem) -> Void = { _ in }
    ) -> LibretroSystem? {
        ConsoleCatalog.all.first { $0.key == consoleKey }.map {
            var system = LibretroSystem(console: $0, core: core, extensions: extensions)
            setUp(&system)
            return system
        }
    }

    static let all = standard + onDemand

    static func systems(forConsoleKeys keys: [String]) -> [LibretroSystem] {
        all.filter { keys.contains($0.console.key) }
    }

    /// Each core once, in the order the systems first name it.
    static func cores(of systems: [LibretroSystem]) -> [LibretroCoreID] {
        systems.reduce(into: []) { cores, system in
            if !cores.contains(system.core) { cores.append(system.core) }
        }
    }

    static func system(forConsoleKey key: String) -> LibretroSystem? {
        all.first { $0.console.key == key }
    }
}

/// Tells which console a file is a game for. Not tied to an actor: it
/// blocks on disk I/O and runs off the main actor.
protocol LibretroGameIdentifying: Sendable {
    /// `group` is the hint the user gave the file's media directory.
    func system(of file: URL, group: String?, among systems: [LibretroSystem]) -> LibretroSystem?
}

/// Goes by file type, a zip by its members'. Types several consoles share
/// go by the directory's group or the nearest folder named after a console.
/// Without either they list when one console reads them, or when Nintendo's
/// disc header tells which.
struct LibretroGameIdentifierImpl: LibretroGameIdentifying {
    static let shared: Set<String> = ["cue", "chd", "iso", "pbp", "cso", "gcm", "rvz", "gcz", "ciso", "wbfs", "wia", "wad"]

    let zipReader: ZipDirectoryReading
    let discReader: NintendoDiscReading
    let files: FileDescribing

    /// Nil for what is not a file.
    private func fileSize(_ file: URL) -> UInt64? {
        guard let description = try? files.describe(file), !description.isDirectory else { return nil }
        return UInt64(description.size)
    }

    func system(of file: URL, group: String?, among systems: [LibretroSystem]) -> LibretroSystem? {
        let fileExtension = file.pathExtension.lowercased()
        if let system = wholeFolderSystem(of: file, group: group, among: systems) { return system }
        if fileExtension == "zip" {
            let romSets = systems.filter(\.usesROMSets)
            if !romSets.isEmpty, let key = Self.namedConsole(of: file, group: group),
               let system = romSets.first(where: { $0.console.key == key }) {
                return system.isFirmware(file) ? nil : system
            }
            // The largest match, as the player picks it.
            return (zipReader.members(ofArchive: file) ?? [])
                .sorted { $0.size > $1.size }
                .lazy
                .compactMap { member in
                    member.path.last.flatMap { Self.system(name: $0, size: { member.size }, among: systems) }
                }
                .first
        }
        if Self.shared.contains(fileExtension) {
            let readers = systems.filter { $0.extensions.contains(fileExtension) }
            let named = Self.namedConsole(of: file, group: group)
            // Often kept together, and folders do not tell them apart then.
            if named.map(Self.nintendoDiscKeys.contains) ?? (readers.count > 1), let key = nintendoConsole(of: file, among: readers) {
                return readers.first { $0.console.key == key }
            }
            if let named { return readers.first { $0.console.key == named } }
            return readers.count == 1 ? readers.first : nil
        }
        return Self.system(name: file.lastPathComponent, size: { fileSize(file) }, among: systems)
    }

    /// Zips and folders in the folder of a console whose games are either.
    private func wholeFolderSystem(of file: URL, group: String?, among systems: [LibretroSystem]) -> LibretroSystem? {
        let candidates = systems.filter(\.takesWholeFolders)
        guard !candidates.isEmpty, ["", "zip"].contains(file.pathExtension.lowercased()) || file.hasDirectoryPath,
              let key = Self.namedConsole(of: file, group: group) else { return nil }
        return candidates.first { $0.console.key == key }
    }

    private static let nintendoDiscKeys: Set<String> = [DolphinProvider.gameCube.key, DolphinProvider.wii.key]

    private func nintendoConsole(of file: URL, among readers: [LibretroSystem]) -> String? {
        guard readers.contains(where: { Self.nintendoDiscKeys.contains($0.console.key) }), let disc = discReader.disc(at: file) else { return nil }
        return disc.platform == .wii ? DolphinProvider.wii.key : DolphinProvider.gameCube.key
    }

    private static func system(name: String, size: () -> UInt64?, among systems: [LibretroSystem]) -> LibretroSystem? {
        let fileExtension = (name as NSString).pathExtension.lowercased()
        guard !shared.contains(fileExtension),
              let system = systems.first(where: { $0.extensions.contains(fileExtension) }) else { return nil }
        // .md is also Markdown. Mega Drive dumps are whole kilobytes and
        // far larger than any README.
        if fileExtension == "md" {
            guard let size = size(), size >= 32 * 1024, size.isMultiple(of: 1024) else { return nil }
        }
        return system
    }

    /// Looks at every console, also ones the player does not run: a
    /// PlayStation 3 folder inside a PSP one holds no PSP games.
    private static func namedConsole(of file: URL, group: String?) -> String? {
        let folders = file.deletingLastPathComponent().pathComponents.reversed()
        return ([group].compactMap { $0 } + folders).lazy.compactMap { name -> String? in
            let plain = String(name.lowercased().filter { $0.isLetter || $0.isNumber })
            return LibretroSystem.onDemand.first { $0.folderNames.contains(plain) }?.console.key
                ?? ConsoleCatalog.all.first { $0.key == plain }?.key
        }.first
    }
}
