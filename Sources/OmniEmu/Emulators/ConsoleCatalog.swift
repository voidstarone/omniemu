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
        ("Nintendo - Nintendo DS", Console(key: "nds", title: "Nintendo DS")),
        ("Nintendo - Nintendo 64", Console(key: "n64", title: "Nintendo 64")),
        ("Nintendo - GameCube", DolphinProvider.gameCube),
        ("Nintendo - Wii", DolphinProvider.wii),
        ("Nintendo - Wii U", CemuProvider.console),
        ("Sega - Mega Drive - Genesis", Console(key: "genesis", title: "Sega Genesis")),
        ("Sega - Master System - Mark III", Console(key: "sms", title: "Sega Master System")),
        ("Sega - SG-1000", Console(key: "sg1000", title: "Sega SG-1000")),
        ("Sega - Game Gear", Console(key: "gamegear", title: "Sega Game Gear")),
        ("Sega - Mega-CD - Sega CD", Console(key: "segacd", title: "Sega CD")),
        ("Sega - Saturn", Console(key: "saturn", title: "Sega Saturn")),
        ("Sega - Dreamcast", Console(key: "dreamcast", title: "Sega Dreamcast")),
        ("Microsoft - Xbox", Console(key: "xbox", title: "Xbox")),
        ("Microsoft - Xbox 360", MacXenosProvider.console),
        ("NEC - PC Engine - TurboGrafx 16", Console(key: "pce", title: "PC Engine")),
        ("NEC - PC Engine CD - TurboGrafx-CD", Console(key: "pcenginecd", title: "PC Engine CD")),
        ("Atari - 2600", Console(key: "a2600", title: "Atari 2600")),
        ("Atari - 5200", Console(key: "a5200", title: "Atari 5200")),
        ("Atari - 7800", Console(key: "a7800", title: "Atari 7800")),
        ("Atari - Lynx", Console(key: "lynx", title: "Atari Lynx")),
        ("SNK - Neo Geo", Console(key: "neogeo", title: "Neo Geo")),
        ("SNK - Neo Geo Pocket", Console(key: "ngp", title: "Neo Geo Pocket")),
        ("SNK - Neo Geo Pocket Color", Console(key: "ngpc", title: "Neo Geo Pocket Color")),
        ("DOS", Console(key: "dos", title: "MS-DOS")),
    ]

    /// Consoles libretro has no system directory for, so no thumbnails.
    private static let withoutLibretroDirectory = [PS4GameScannerImpl.console]

    /// Every console the catalog knows, oldest first.
    static let all: [Console] = oldestFirst(byLibretroName.map(\.1) + withoutLibretroDirectory, key: \.key)

    /// When each console first went on sale anywhere, oldest first; ones
    /// of the same year are in the order they came out. Arcade games span
    /// every year and lead, as arcades came before the home consoles.
    static let releases: [(key: String, year: Int)] = [
        ("arcade", 1971),
        ("a2600", 1977),
        ("dos", 1981),
        ("a5200", 1982),
        ("nes", 1983), ("sg1000", 1983),
        ("sms", 1985),
        ("a7800", 1986),
        ("pce", 1987),
        ("genesis", 1988), ("pcenginecd", 1988),
        ("gb", 1989), ("lynx", 1989),
        ("neogeo", 1990), ("gamegear", 1990), ("snes", 1990),
        ("segacd", 1991),
        ("saturn", 1994), ("psx", 1994),
        ("n64", 1996),
        ("gbc", 1998), ("ngp", 1998), ("dreamcast", 1998),
        ("ngpc", 1999),
        ("ps2", 2000),
        ("gba", 2001), ("gamecube", 2001), ("xbox", 2001),
        ("nds", 2004), ("psp", 2004),
        ("xbox360", 2005),
        ("ps3", 2006), ("wii", 2006),
        ("wiiu", 2012),
        ("ps4", 2013),
    ]

    private static let releaseRank = Dictionary(
        releases.enumerated().map { ($0.element.key, $0.offset) },
        uniquingKeysWith: { first, _ in first }
    )

    /// `items` ordered by when their console came out. Consoles the
    /// catalog does not know keep their order, after the known ones.
    static func oldestFirst<Item>(_ items: [Item], key: (Item) -> String) -> [Item] {
        items.enumerated()
            .map { (rank: releaseRank[key($0.element)] ?? releases.count, offset: $0.offset, item: $0.element) }
            .sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
            .map(\.item)
    }

    static func isKnown(_ key: String) -> Bool {
        all.contains { $0.key == key }
    }

    /// The console with `key`; one named after the key when the catalog has
    /// none (MAME software lists).
    static func console(forKey key: String) -> Console {
        all.first { $0.key == key } ?? Console(key: key, title: GameDefinition.prettySystem(key))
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
        ("neogeo", "SNK - Neo Geo"),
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

    /// MAME's software-list machine for a console, "megadriv" for "genesis".
    static func mameSoftwareList(forConsoleKey key: String) -> String? {
        directoryName(forConsoleKey: key).flatMap { name in
            mameSoftwareListToLibretro.first { $0.1 == name }?.0
        }
    }
}
