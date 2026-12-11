import Foundation

/// Picks the game the Preferences "Detect devices" probe boots MAME with.
/// Any working set boots far enough to print the input listing; a light gun
/// game is preferred so gun devices are enumerated. Pure.
enum MAMEProbeGame {
    static func choose(from games: [GameDefinition]) -> String? {
        (games.first { $0.emulatorID == "mame" && $0.isLightGun }
            ?? games.first { $0.emulatorID == "mame" })?.shortName
    }
}
