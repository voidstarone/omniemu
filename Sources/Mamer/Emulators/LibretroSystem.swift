import Foundation

/// A libretro core as libretro's build server names it.
struct LibretroCoreID: Hashable, Sendable {
    /// "nestopia" for nestopia_libretro.dylib.
    let name: String
    let displayName: String
    /// The folder of support files the core needs in the system folder,
    /// which the build server offers as a zip of the same name.
    var supportFolder: String?

    var fileName: String { "\(name)_libretro.dylib" }
}

/// A console the built-in player runs: its core, its file types and how
/// the core is set up for it.
struct LibretroSystem: Equatable, Sendable {
    let console: ConsoleCatalog.Console
    let core: LibretroCoreID
    let extensions: Set<String>
    /// Folder names collections use for the console's games. Disc images
    /// look alike from outside, so for them the folder decides.
    var folderNames: Set<String> = []
    /// Saves may be shorter than the core announces at first.
    var hasShortSaves = false
    /// What is plugged into the console, libretro device id by port.
    var devices: [Int: Int] = [:]
    /// Core options that differ from the core's defaults.
    var options: [String: String] = [:]
    /// The console's own BIOS files, by region; one of them is enough.
    var firmware: [LibretroFirmware] = []

    private static let genesisPlusGX = LibretroCoreID(name: "genesis_plus_gx", displayName: "Genesis Plus GX")

    /// The consoles every built-in player runs.
    static let standard: [LibretroSystem] = {
        let gambatte = LibretroCoreID(name: "gambatte", displayName: "Gambatte")
        return [
            make("nes", LibretroCoreID(name: "nestopia", displayName: "Nestopia"), ["nes", "unf", "unif"]),
            make("snes", LibretroCoreID(name: "snes9x", displayName: "Snes9x"), ["sfc", "smc"]),
            // .bin is left out: it is mostly disc tracks.
            make("genesis", genesisPlusGX, ["md", "gen", "smd"]),
            make("gb", gambatte, ["gb"]),
            make("gbc", gambatte, ["gbc"]),
        ].compactMap { $0 }
    }()

    /// Consoles that stay off until the user picks the player for them:
    /// other emulators cover many, and the 3D ones' cores are large.
    static let optional: [LibretroSystem] = [
        // The core's GPU renderer draws nothing on macOS; Angrylion draws
        // on the CPU, exactly as the console did.
        make("n64", LibretroCoreID(name: "mupen64plus_next", displayName: "Mupen64Plus-Next"), ["n64", "z64", "v64"]) {
            $0.folderNames = ["n64", "nintendo64"]
            $0.options = ["mupen64plus-rdp-plugin": "angrylion", "mupen64plus-rsp-plugin": "cxd4"]
        },
        // SwanStation is faster but aims both guns at one spot.
        make("psx", LibretroCoreID(name: "mednafen_psx_hw", displayName: "Beetle PSX HW"), ["cue", "chd", "pbp"]) {
            $0.folderNames = ["psx", "ps1", "playstation", "playstation1", "sonyplaystation"]
            // DualShocks that start digital, as real ones do; games that
            // read the sticks turn them on.
            $0.devices = [0: 517, 1: 517]
            $0.options = ["beetle_psx_hw_analog_toggle": "enabled"]
            $0.firmware = [
                LibretroFirmware(fileName: "scph5500.bin", md5: "8dd7d5296a650fac7319bce665a6a53c"),
                LibretroFirmware(fileName: "scph5501.bin", md5: "490f666e1afb15b7362b406ed1cea246"),
                LibretroFirmware(fileName: "scph5502.bin", md5: "32736f17079d0b2b7024407c39bd3050"),
            ]
        },
        make("saturn", LibretroCoreID(name: "mednafen_saturn", displayName: "Beetle Saturn"), ["cue", "chd"]) {
            $0.folderNames = ["saturn", "segasaturn"]
            $0.firmware = [
                LibretroFirmware(fileName: "sega_101.bin", md5: "85ec9ca47d8f6807718151cbcca8b964"),
                LibretroFirmware(fileName: "mpr-17933.bin", md5: "3240872c70984b6cbfda1586cab68dbe"),
            ]
        },
        make("dreamcast", LibretroCoreID(name: "flycast", displayName: "Flycast"), ["gdi", "cdi", "chd"]) {
            $0.folderNames = ["dreamcast", "segadreamcast"]
            // Flycast leaves the ports empty until told.
            $0.devices = [0: 1, 1: 1, 2: 1, 3: 1]
            // A memory card per game never fills up.
            $0.options = ["reicast_per_content_vmus": "All VMUs"]
        },
        make("psp", LibretroCoreID(name: "ppsspp", displayName: "PPSSPP", supportFolder: "PPSSPP"), ["iso", "cso", "pbp", "chd"]) {
            $0.folderNames = ["psp", "playstationportable", "sonypsp"]
        },
        make("gba", LibretroCoreID(name: "mgba", displayName: "mGBA"), ["gba"]) {
            $0.folderNames = ["gba", "gameboyadvance"]
            $0.hasShortSaves = true
        },
        make("sms", genesisPlusGX, ["sms"]) {
            $0.folderNames = ["sms", "mastersystem", "segamastersystem"]
        },
        make("gamegear", genesisPlusGX, ["gg"]) {
            $0.folderNames = ["gamegear", "segagamegear", "gg"]
        },
        make("sg1000", genesisPlusGX, ["sg"]) {
            $0.folderNames = ["sg1000", "segasg1000"]
        },
        make("segacd", genesisPlusGX, ["cue", "chd", "iso"]) {
            $0.folderNames = ["segacd", "megacd", "segamegacd", "segacdmegacd", "megacdsegacd"]
            // The console's own memory holds only a few games' saves.
            $0.options = ["genesis_plus_gx_system_bram": "per game", "genesis_plus_gx_cart_bram": "per game"]
            $0.firmware = [
                ("bios_CD_U.bin", "2efd74e3232ff260e371b99f84024f7f"),
                ("bios_CD_U.bin", "854b9150240a198070150e4566ae1290"),
                ("bios_CD_E.bin", "e66fa1dc5820d254611fdcdba0662372"),
                ("bios_CD_J.bin", "278a9397d192149e84e820ac621a8edd"),
            ].map { LibretroFirmware(fileName: $0.0, md5: $0.1, size: 128 * 1024) }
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

    /// What the player runs once picked for these optional consoles.
    static func enabled(optionalConsoles: [String]) -> [LibretroSystem] {
        standard + optional.filter { optionalConsoles.contains($0.console.key) }
    }

    static func system(forConsoleKey key: String) -> LibretroSystem? {
        (standard + optional).first { $0.console.key == key }
    }
}

/// Tells which console a file is a game for. Not tied to an actor: it
/// blocks on disk I/O and runs off the main actor.
protocol LibretroGameIdentifying: Sendable {
    /// `group` is the hint the user gave the file's media directory.
    func system(of file: URL, group: String?, among systems: [LibretroSystem]) -> LibretroSystem?
}

/// Goes by file type, a zip by its members'. Types several consoles share
/// go by the directory's group or the nearest folder named after a console,
/// and without either only when one console reads them.
struct LibretroGameIdentifierImpl: LibretroGameIdentifying {
    private static let shared: Set<String> = ["cue", "chd", "iso", "pbp"]

    var zipReader: ZipDirectoryReading = ZipDirectoryReaderImpl()
    var fileSize: @Sendable (URL) -> UInt64? = { url in
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(UInt64.init)
    }

    func system(of file: URL, group: String?, among systems: [LibretroSystem]) -> LibretroSystem? {
        let fileExtension = file.pathExtension.lowercased()
        if fileExtension == "zip" {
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
            if let key = Self.namedConsole(of: file, group: group) {
                return readers.first { $0.console.key == key }
            }
            return readers.count == 1 ? readers[0] : nil
        }
        return Self.system(name: file.lastPathComponent, size: { fileSize(file) }, among: systems)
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
    /// PlayStation 2 folder inside a PSP one holds no PSP games.
    private static func namedConsole(of file: URL, group: String?) -> String? {
        let folders = file.deletingLastPathComponent().pathComponents.reversed()
        return ([group].compactMap { $0 } + folders).lazy.compactMap { name -> String? in
            let plain = String(name.lowercased().filter { $0.isLetter || $0.isNumber })
            return LibretroSystem.optional.first { $0.folderNames.contains(plain) }?.console.key
                ?? ConsoleCatalog.all.first { $0.key == plain }?.key
        }.first
    }
}
