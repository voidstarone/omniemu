import Foundation

/// Search text split into title words and platform words. A word that
/// names a platform in the library, by console key ("ps2", "snes"),
/// emulator id ("mame", "pcsx2") or a common alias ("ps1"), restricts the
/// results to that platform instead of matching titles. Several platform
/// words OR together. This filter lives in the search only: the sidebar's
/// console checkboxes are left as they are.
struct LibrarySearchQuery: Equatable {
    /// Lower-cased console keys and emulator ids; empty means any platform.
    let platforms: Set<String>
    /// The remaining words, matched as one substring of the title.
    let text: String

    /// Other names people type for a console key.
    private static let aliases: [String: String] = [
        "ps1": "psx",
        "psone": "psx",
        "megadrive": "genesis",
        "tg16": "pce",
        "turbografx": "pce",
        "msdos": "dos",
        "dosbox": "dos",
        "x360": "xbox360",
        "gc": "gamecube",
        "ngc": "gamecube",
        // Names from other regions, whichever one the screen uses.
        "famicom": "nes",
        "ファミコン": "nes",
        "superfamicom": "snes",
        "sfc": "snes",
        "スーパーファミコン": "snes",
        "メガドライブ": "genesis",
        "mastersystem": "sms",
        "markiii": "sms",
        "megacd": "segacd",
        "mega-cd": "segacd",
        "turbografx-16": "pce",
        "pcengine": "pce",
        "turbografx-cd": "pcenginecd",
    ]

    /// Platform keys that are also ordinary title words ("Arcade",
    /// "Genesis"); typed on their own they stay title words. Their
    /// platforms stay reachable by another word: "mame" for arcade,
    /// "megadrive" for Genesis.
    private static let titleWords: Set<String> = [
        "arcade",
        "genesis",
    ]

    var isEmpty: Bool { platforms.isEmpty && text.isEmpty }

    /// `games` supplies the platform vocabulary: only platforms that are
    /// actually in the library count, so other words stay title words.
    init(_ raw: String, platformsIn games: [GameDefinition]) {
        let known = Set(games.flatMap { [$0.consoleKey.lowercased(), $0.emulatorID.lowercased()] })
        var platforms: Set<String> = []
        var words: [Substring] = []
        for word in raw.split(whereSeparator: \.isWhitespace) {
            let key = word.lowercased()
            let platform = Self.aliases[key] ?? key
            if known.contains(platform), !Self.titleWords.contains(key) {
                platforms.insert(platform)
            } else {
                words.append(word)
            }
        }
        self.platforms = platforms
        self.text = words.joined(separator: " ")
    }

    func matches(_ game: GameDefinition) -> Bool {
        if !platforms.isEmpty,
           !platforms.contains(game.consoleKey.lowercased()),
           !platforms.contains(game.emulatorID.lowercased()) {
            return false
        }
        return text.isEmpty || Self.searchableTitles(of: game).contains { $0.localizedCaseInsensitiveContains(text) }
    }

    /// The titles a game is found by: the displayed title first, then its
    /// own title when the user renamed it, so it stays findable under both.
    static func searchableTitles(of game: GameDefinition) -> [String] {
        game.customTitle == nil ? [game.title] : [game.displayTitle, game.title]
    }
}
