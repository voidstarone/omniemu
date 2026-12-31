import Foundation

/// A name that is not the same in every market. The region picks the name
/// and the app's language how it is written: "Famicom" is ファミコン for
/// someone who reads Japanese.
struct RegionalName: Equatable, Sendable {
    let standard: LocalizedStringResource
    var elsewhere: [ConsoleNameRegion: LocalizedStringResource] = [:]

    func text(in region: ConsoleNameRegion) -> String {
        String(localized: elsewhere[region] ?? standard)
    }
}

/// What consoles are called in one market. `ConsoleCatalog` titles stay as
/// they are: they are stored with the library, and these are laid over them
/// for the screen.
struct ConsoleNames: Equatable, Sendable {
    let region: ConsoleNameRegion

    static let standard = ConsoleNames(region: .northAmerica)

    func name(of console: ConsoleCatalog.Console) -> String {
        if let name = Self.names[console.key] { return name.text(in: region) }
        return console.title == GameDefinition.unknownSystem ? String(localized: "Unknown") : console.title
    }

    /// The console under its name in this market.
    func naming(_ console: ConsoleCatalog.Console) -> ConsoleCatalog.Console {
        ConsoleCatalog.Console(key: console.key, title: name(of: console))
    }

    /// By console key. Consoles missing here (MAME software lists the
    /// catalog does not know) keep their title.
    private static let names: [String: RegionalName] = [
        "arcade": RegionalName(standard: "Arcade"),
        "psx": RegionalName(standard: "PlayStation"),
        "ps2": RegionalName(standard: "PlayStation 2"),
        "ps3": RegionalName(standard: "PlayStation 3"),
        "ps4": RegionalName(standard: "PlayStation 4"),
        "psp": RegionalName(standard: "PlayStation Portable"),
        "nes": RegionalName(standard: "NES", elsewhere: [.japan: "Famicom", .southKorea: "Comboy"]),
        "snes": RegionalName(
            standard: "Super Nintendo", elsewhere: [.japan: "Super Famicom", .southKorea: "Super Comboy"]
        ),
        "n64": RegionalName(standard: "Nintendo 64", elsewhere: [.southKorea: "Comboy 64"]),
        "gamecube": RegionalName(standard: "GameCube"),
        "wii": RegionalName(standard: "Wii"),
        "wiiu": RegionalName(standard: "Wii U"),
        "xbox": RegionalName(standard: "Xbox"),
        "xbox360": RegionalName(standard: "Xbox 360"),
        "gb": RegionalName(standard: "Game Boy", elsewhere: [.southKorea: "Mini Comboy"]),
        "gbc": RegionalName(standard: "Game Boy Color"),
        "gba": RegionalName(standard: "Game Boy Advance"),
        "nds": RegionalName(standard: "Nintendo DS"),
        "sg1000": RegionalName(standard: "Sega SG-1000"),
        "sms": RegionalName(
            standard: "Sega Master System", elsewhere: [.japan: "Sega Mark III", .southKorea: "Samsung Gam*Boy"]
        ),
        "genesis": RegionalName(standard: "Sega Mega Drive", elsewhere: [
            .northAmerica: "Sega Genesis", .southKorea: "Samsung Super Gam*Boy",
        ]),
        "segacd": RegionalName(standard: "Sega Mega-CD", elsewhere: [.northAmerica: "Sega CD", .brazil: "Sega CD"]),
        "gamegear": RegionalName(standard: "Sega Game Gear", elsewhere: [.southKorea: "Samsung Handy Gam*Boy"]),
        "saturn": RegionalName(standard: "Sega Saturn", elsewhere: [.southKorea: "Samsung Saturn"]),
        "dreamcast": RegionalName(standard: "Sega Dreamcast"),
        "pce": RegionalName(standard: "PC Engine", elsewhere: [.northAmerica: "TurboGrafx-16"]),
        "pcenginecd": RegionalName(standard: "PC Engine CD", elsewhere: [
            .northAmerica: "TurboGrafx-CD", .japan: "PC Engine CD-ROM²",
        ]),
        "a2600": RegionalName(standard: "Atari 2600", elsewhere: [.japan: "Atari 2800"]),
        "a5200": RegionalName(standard: "Atari 5200"),
        "a7800": RegionalName(standard: "Atari 7800"),
        "lynx": RegionalName(standard: "Atari Lynx"),
        "neogeo": RegionalName(standard: "Neo Geo"),
        "ngp": RegionalName(standard: "Neo Geo Pocket"),
        "ngpc": RegionalName(standard: "Neo Geo Pocket Color"),
        "dos": RegionalName(standard: "MS-DOS"),
    ]
}
