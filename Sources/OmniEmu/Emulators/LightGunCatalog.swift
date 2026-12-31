import Foundation

/// Curated light-gun game lists for console platforms, matched by title
/// keyword. Console backends have no MAME-style control metadata, so the
/// catalog is the light-gun source of truth; a Get Info override can still
/// correct any entry.
enum LightGunCatalog {
    static func isLightGun(consoleKey: String, title: String) -> Bool {
        guard let keywords = keywordsByConsole[consoleKey] else { return false }
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return keywords.contains { folded.contains($0) }
    }

    private static let keywordsByConsole: [String: [String]] = [
        "ps2": [
            "time crisis", "vampire night", "ninja assault", "dino stalker",
            "virtua cop", "gunfighter", "endgame", "dead aim", "crisis zone",
            "gunvari", "starsky", "cocoto funfair",
        ],
        "psx": [
            "time crisis", "point blank", "elemental gearbolt", "crypt killer",
            "area 51", "maximum force", "lethal enforcers", "die hard trilogy",
            "project horned owl", "gunfighter", "resident evil survivor",
            "judge dredd",
        ],
        "ps3": [
            "time crisis", "deadstorm", "house of the dead", "the shoot",
        ],
        "wii": [
            "ghost squad", "house of the dead", "umbrella chronicles",
            "darkside chronicles", "dead space extraction", "dead space - extraction",
            "gunblade", "target terror", "link's crossbow training",
        ],
        "sms": [
            "safari hunt", "marksman shooting", "trap shooting", "shooting gallery",
            "rescue mission", "gangster town", "wanted", "assault city",
            "operation wolf", "missile defense 3-d", "space gun", "laser ghost",
            "rambo iii",
        ],
        "segacd": [
            "lethal enforcers", "snatcher", "corpse killer", "crime patrol",
            "mad dog mccree", "mad dog ii", "who shot johnny rock",
            "ground zero texas",
        ],
        "saturn": [
            "virtua cop", "house of the dead", "area 51", "maximum force",
            "crypt killer", "die hard trilogy", "chaos control",
            "mechanical violator hakaider", "death crimson",
        ],
        "dreamcast": [
            "house of the dead", "confidential mission", "virtua cop",
            "death crimson",
        ],
        "nes": [
            "duck hunt", "hogan's alley", "wild gunman", "gumshoe",
            "operation wolf", "freedom force", "to the earth", "barker bill",
            "baby boomer", "chiller", "gotcha", "laser invasion",
            "mechanized attack", "shooting range", "bayou billy", "gun sight",
        ],
        "snes": [
            "super scope 6", "nintendo scope 6", "battle clash", "metal combat",
            "yoshi's safari", "bazooka blitzkrieg", "operation thunderbolt",
            "x-zone", "tin star", "lethal enforcers",
            "t2 - the arcade game", "terminator 2 - the arcade game",
        ],
        "genesis": [
            "menacer", "body count", "lethal enforcers",
            "t2 - the arcade game", "terminator 2 - the arcade game",
        ],
    ]
}
