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
            "gunvari", "starsky",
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
    ]
}
