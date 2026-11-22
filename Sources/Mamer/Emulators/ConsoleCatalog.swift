import Foundation

/// Console groupings shared by every emulator backend. A console is the
/// platform a game runs on ("PlayStation"), independent of which backend
/// launches it; the filter sidebar groups games by console, so DuckStation
/// and RetroArch PlayStation games land in the same row.
///
/// libretro system directory names are the interchange format: MAME
/// software lists reach the table through their thumbnail directory names,
/// RetroArch playlists through their file/db names.
enum ConsoleCatalog {
    struct Console: Equatable, Sendable {
        let key: String
        let title: String
    }

    /// libretro system directory name -> console.
    private static let byLibretroName: [(String, Console)] = [
        ("MAME", Console(key: "arcade", title: "Arcade")),
        ("Sony - PlayStation", Console(key: "psx", title: "PlayStation")),
        ("Sony - PlayStation 2", Console(key: "ps2", title: "PlayStation 2")),
        ("Sony - PlayStation 3", Console(key: "ps3", title: "PlayStation 3")),
        ("Nintendo - Super Nintendo Entertainment System", Console(key: "snes", title: "Super Nintendo")),
        ("Nintendo - Nintendo Entertainment System", Console(key: "nes", title: "NES")),
        ("Nintendo - Game Boy", Console(key: "gb", title: "Game Boy")),
        ("Nintendo - Game Boy Color", Console(key: "gbc", title: "Game Boy Color")),
        ("Nintendo - Game Boy Advance", Console(key: "gba", title: "Game Boy Advance")),
        ("Nintendo - Nintendo 64", Console(key: "n64", title: "Nintendo 64")),
        ("Sega - Mega Drive - Genesis", Console(key: "genesis", title: "Sega Genesis")),
        ("Sega - Master System - Mark III", Console(key: "sms", title: "Sega Master System")),
        ("Sega - Game Gear", Console(key: "gamegear", title: "Sega Game Gear")),
        ("Sega - Mega-CD - Sega CD", Console(key: "segacd", title: "Sega CD")),
        ("Sega - Saturn", Console(key: "saturn", title: "Sega Saturn")),
        ("NEC - PC Engine - TurboGrafx 16", Console(key: "pce", title: "PC Engine")),
        ("NEC - PC Engine CD - TurboGrafx-CD", Console(key: "pcenginecd", title: "PC Engine CD")),
        ("Atari - 2600", Console(key: "a2600", title: "Atari 2600")),
        ("Atari - 5200", Console(key: "a5200", title: "Atari 5200")),
        ("Atari - 7800", Console(key: "a7800", title: "Atari 7800")),
        ("Atari - Lynx", Console(key: "lynx", title: "Atari Lynx")),
        ("SNK - Neo Geo Pocket", Console(key: "ngp", title: "Neo Geo Pocket")),
        ("SNK - Neo Geo Pocket Color", Console(key: "ngpc", title: "Neo Geo Pocket Color")),
    ]

    /// Console for a libretro system directory name, e.g. from a RetroArch
    /// playlist file name or db_name.
    static func console(forLibretroName name: String) -> Console? {
        byLibretroName.first { $0.0 == name }?.1
    }

    /// libretro directory name for a console key, for thumbnail downloads.
    static func directoryName(forConsoleKey key: String) -> String? {
        byLibretroName.first { $0.1.key == key }?.0
    }

    /// Consoles a configured emulator can produce, regardless of whether any
    /// games are currently scanned. The sidebar lists these with a zero count
    /// so a console that is set up but has no games yet still appears.
    /// RetroArch is playlist-driven and cannot be enumerated up front.
    /// `softwareListMachines` and `hasArcadeDirectories` describe a MAME
    /// config; other backends ignore them. Console emulators declare their
    /// console on their provider, so the title lives in one place.
    static func configuredConsoles(
        emulatorID: String,
        softwareListMachines: [String],
        hasArcadeDirectories: Bool
    ) -> [Console] {
        switch emulatorID {
        case "pcsx2":
            return [PCSX2Provider.console]
        case "duckstation":
            return [DuckStationProvider.console]
        case "rpcs3":
            return [RPCS3Provider.console]
        case "mame":
            var consoles: [Console] = []
            if hasArcadeDirectories {
                consoles.append(Console(key: "arcade", title: "Arcade"))
            }
            for machine in softwareListMachines {
                let console = console(forMAMESoftwareList: machine)
                    ?? Console(key: machine, title: prettyMachine(machine))
                if !consoles.contains(console) {
                    consoles.append(console)
                }
            }
            return consoles
        default:
            return []
        }
    }

    /// Same capitalization as `GameDefinition.prettySystem`, inlined so this
    /// file stays independent of the library model.
    private static func prettyMachine(_ key: String) -> String {
        guard !key.isEmpty else { return "Unknown" }
        let upper = key.prefix(1).uppercased() + key.dropFirst()
        return upper.replacingOccurrences(of: "_", with: " ")
    }

    /// Console for a MAME software-list machine name ("megadriv", "snes").
    /// Machine names mirror their libretro thumbnail directory entries.
    static func console(forMAMESoftwareList machine: String) -> Console? {
        switch machine {
        case "megadriv", "genesis": return console(forLibretroName: "Sega - Mega Drive - Genesis")
        case "snes": return console(forLibretroName: "Nintendo - Super Nintendo Entertainment System")
        case "nes": return console(forLibretroName: "Nintendo - Nintendo Entertainment System")
        case "gb": return console(forLibretroName: "Nintendo - Game Boy")
        case "gbc": return console(forLibretroName: "Nintendo - Game Boy Color")
        case "gba": return console(forLibretroName: "Nintendo - Game Boy Advance")
        case "n64": return console(forLibretroName: "Nintendo - Nintendo 64")
        case "pce": return console(forLibretroName: "NEC - PC Engine - TurboGrafx 16")
        case "pcenginecd": return console(forLibretroName: "NEC - PC Engine CD - TurboGrafx-CD")
        case "segacd": return console(forLibretroName: "Sega - Mega-CD - Sega CD")
        case "sms": return console(forLibretroName: "Sega - Master System - Mark III")
        case "gamegear": return console(forLibretroName: "Sega - Game Gear")
        case "saturn": return console(forLibretroName: "Sega - Saturn")
        case "psx": return console(forLibretroName: "Sony - PlayStation")
        case "ngp": return console(forLibretroName: "SNK - Neo Geo Pocket")
        case "ngpc": return console(forLibretroName: "SNK - Neo Geo Pocket Color")
        case "a2600": return console(forLibretroName: "Atari - 2600")
        case "a5200": return console(forLibretroName: "Atari - 5200")
        case "a7800": return console(forLibretroName: "Atari - 7800")
        case "lynx": return console(forLibretroName: "Atari - Lynx")
        default: return nil
        }
    }
}
