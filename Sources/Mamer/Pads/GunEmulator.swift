import Foundation

/// An emulator that plays light guns, and takes their button layouts.
/// Supporting another one means adding a value here and its writer.
struct GunEmulator: Sendable {
    /// `BackendID` of the emulator.
    let id: String
    /// Consoles it plays guns on.
    let consoleKeys: Set<String>
    /// Whether the title alone decides which of a console's guns a game
    /// gets; otherwise the emulator knows better, and it is only a guess.
    var goesByTitle = false

    static let all = [
        GunEmulator(id: BackendID.mame, consoleKeys: ["arcade"]),
        GunEmulator(id: BackendID.duckStation, consoleKeys: ["psx"]),
        GunEmulator(id: BackendID.pcsx2, consoleKeys: ["ps2"]),
        GunEmulator(id: BackendID.rpcs3, consoleKeys: ["ps3"]),
        GunEmulator(
            id: BackendID.libretro,
            consoleKeys: ["nes", "snes", "genesis", "segacd", "sms", "psx", "ps2", "saturn", "dreamcast", "wii", "arcade"],
            goesByTitle: true
        ),
    ]

    static func emulator(id: String, consoleKey: String) -> GunEmulator? {
        all.first { $0.id == id && $0.consoleKeys.contains(consoleKey) }
    }

    /// Guns (`ConsoleGunCatalog` keys) a game may be played with, the
    /// likeliest first; none for other games.
    static func gunKeys(for game: GameDefinition) -> [String] {
        guard game.isLightGun, let emulator = emulator(id: game.emulatorID, consoleKey: game.consoleKey) else { return [] }
        let keys = ConsoleGunCatalog.keys(forConsoleKey: game.consoleKey)
        guard let likely = LibretroLightGun.gun(consoleKey: game.consoleKey, title: game.title)?.key else { return keys }
        return emulator.goesByTitle ? [likely] : [likely] + keys.filter { $0 != likely }
    }
}
