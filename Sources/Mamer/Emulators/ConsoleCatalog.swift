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
        ("Sony - PlayStation Portable", Console(key: "psp", title: "PlayStation Portable")),
        ("Nintendo - Super Nintendo Entertainment System", Console(key: "snes", title: "Super Nintendo")),
        ("Nintendo - Nintendo Entertainment System", Console(key: "nes", title: "NES")),
        ("Nintendo - Game Boy", Console(key: "gb", title: "Game Boy")),
        ("Nintendo - Game Boy Color", Console(key: "gbc", title: "Game Boy Color")),
        ("Nintendo - Game Boy Advance", Console(key: "gba", title: "Game Boy Advance")),
        ("Nintendo - Nintendo 64", Console(key: "n64", title: "Nintendo 64")),
        ("Nintendo - GameCube", DolphinProvider.gameCube),
        ("Nintendo - Wii", DolphinProvider.wii),
        ("Sega - Mega Drive - Genesis", Console(key: "genesis", title: "Sega Genesis")),
        ("Sega - Master System - Mark III", Console(key: "sms", title: "Sega Master System")),
        ("Sega - SG-1000", Console(key: "sg1000", title: "Sega SG-1000")),
        ("Sega - Game Gear", Console(key: "gamegear", title: "Sega Game Gear")),
        ("Sega - Mega-CD - Sega CD", Console(key: "segacd", title: "Sega CD")),
        ("Sega - Saturn", Console(key: "saturn", title: "Sega Saturn")),
        ("Sega - Dreamcast", Console(key: "dreamcast", title: "Sega Dreamcast")),
        ("NEC - PC Engine - TurboGrafx 16", Console(key: "pce", title: "PC Engine")),
        ("NEC - PC Engine CD - TurboGrafx-CD", Console(key: "pcenginecd", title: "PC Engine CD")),
        ("Atari - 2600", Console(key: "a2600", title: "Atari 2600")),
        ("Atari - 5200", Console(key: "a5200", title: "Atari 5200")),
        ("Atari - 7800", Console(key: "a7800", title: "Atari 7800")),
        ("Atari - Lynx", Console(key: "lynx", title: "Atari Lynx")),
        ("SNK - Neo Geo Pocket", Console(key: "ngp", title: "Neo Geo Pocket")),
        ("SNK - Neo Geo Pocket Color", Console(key: "ngpc", title: "Neo Geo Pocket Color")),
        ("DOS", Console(key: "dos", title: "MS-DOS")),
    ]

    /// Every console the catalog knows, in table order.
    static var all: [Console] {
        byLibretroName.map(\.1)
    }

    /// Console for a libretro system directory name, e.g. from a RetroArch
    /// playlist file name or db_name.
    static func console(forLibretroName name: String) -> Console? {
        byLibretroName.first { $0.0 == name }?.1
    }

    /// libretro directory name for a console key, for thumbnail downloads.
    static func directoryName(forConsoleKey key: String) -> String? {
        byLibretroName.first { $0.1.key == key }?.0
    }

    /// MAME software-list machine names mapped to their libretro thumbnail
    /// directory names (machine names mirror the libretro directories, so
    /// the console table stays the single source).
    private static let mameSoftwareListToLibretro: [(String, String)] = [
        ("megadriv", "Sega - Mega Drive - Genesis"),
        ("genesis", "Sega - Mega Drive - Genesis"),
        ("snes", "Nintendo - Super Nintendo Entertainment System"),
        ("nes", "Nintendo - Nintendo Entertainment System"),
        ("gb", "Nintendo - Game Boy"),
        ("gbc", "Nintendo - Game Boy Color"),
        ("gba", "Nintendo - Game Boy Advance"),
        ("n64", "Nintendo - Nintendo 64"),
        ("pce", "NEC - PC Engine - TurboGrafx 16"),
        ("pcenginecd", "NEC - PC Engine CD - TurboGrafx-CD"),
        ("segacd", "Sega - Mega-CD - Sega CD"),
        ("sms", "Sega - Master System - Mark III"),
        ("gamegear", "Sega - Game Gear"),
        ("saturn", "Sega - Saturn"),
        ("psx", "Sony - PlayStation"),
        ("ngp", "SNK - Neo Geo Pocket"),
        ("ngpc", "SNK - Neo Geo Pocket Color"),
        ("a2600", "Atari - 2600"),
        ("a5200", "Atari - 5200"),
        ("a7800", "Atari - 7800"),
        ("lynx", "Atari - Lynx"),
    ]

    /// Console for a MAME software-list machine name ("megadriv", "snes").
    static func console(forMAMESoftwareList machine: String) -> Console? {
        mameSoftwareListToLibretro
            .first { $0.0 == machine }
            .flatMap { console(forLibretroName: $0.1) }
    }

    /// Consoles a configured emulator can produce, regardless of whether any
    /// games are currently scanned. The sidebar lists these with a zero count
    /// so a console that is set up but has no games yet still appears.
    /// RetroArch is playlist-driven and cannot be enumerated up front.
    /// `softwareListMachines` and `hasArcadeDirectories` describe a MAME
    /// config; other backends ignore them. Delegates to each backend's
    /// descriptor in EmulatorProviderFactory, so the per-backend list logic
    /// lives with the backend identity.
    static func configuredConsoles(
        emulatorID: String,
        softwareListMachines: [String],
        hasArcadeDirectories: Bool
    ) -> [Console] {
        EmulatorProviderFactory.configuredConsoles(
            emulatorID: emulatorID,
            softwareListMachines: softwareListMachines,
            hasArcadeDirectories: hasArcadeDirectories
        )
    }
}
