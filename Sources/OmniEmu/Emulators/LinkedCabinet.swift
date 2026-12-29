import Foundation
import PlayerControl

/// An arcade game whose cabinet has a screen and a board for each of two
/// players, joined by a cable. The built-in player runs both boards side by
/// side.
struct LinkedCabinet: Equatable, Sendable {
    /// The game and its versions, by MAME's names.
    let sets: Set<String>
    /// One that emulates the cable.
    let core: LibretroCoreID
    /// How the player joins the boards: its option and that one's text.
    let link: [String]
    /// What the player draws around the screens, by its name there.
    let art: String
    /// Seconds until the boards have started and take coins.
    let startTime: Int
    /// Set for a game that MAME does not run, so that `core` also plays it
    /// on one board.
    var solo: Solo?

    /// How a core other than MAME runs a game of MAME's.
    struct Solo: Equatable, Sendable {
        /// Core options that differ from the core's defaults.
        let options: [String: String]
        let states: StateSupport
        /// The core opens the game's disc, not its set.
        let startsDisc: Bool
    }

    var arguments: [String] { link + ["--cabinet", art, "--coin-delay", String(startTime)] }

    private static let timeCrisis2 = LinkedCabinet(
        sets: ["timecrs2", "timecrs2v2b", "timecrs2v1b", "timecrs2v4a", "timecrs2v5a"],
        core: .namcoSystem23, link: ["--linked", ":JVS_PLAYER1=16384"], art: "twin_shooter", startTime: 22
    )
    /// The boards look for each other for half a minute first.
    private static let outRun2 = LinkedCabinet(
        sets: ["outr2"], core: .xemuChihiro,
        link: ["--linked-options", "xemu_chihiro_link_cabinet=xemu_chihiro_link_port"], art: "twin_racer", startTime: 45,
        solo: Solo(
            options: ["xemu_renderer": "opengl", "xemu_chihiro_freeplay": "disabled"], states: .never, startsDisc: true
        )
    )

    #if arch(arm64)
    static let all = [timeCrisis2, outRun2]
    #else
    /// The cores are built for Apple silicon only.
    static let all: [LinkedCabinet] = []
    #endif

    static func cabinet(for game: GameDefinition) -> LinkedCabinet? {
        guard game.emulatorID == BackendID.libretro, game.consoleKey == MAMELauncher.arcadeConsoleKey else { return nil }
        return all.first { $0.sets.contains(game.launchName) }
    }
}

extension GameDefinition {
    /// The game for two players side by side; nil when it has no
    /// `LinkedCabinet`.
    var linkedVariant: GameDefinition? { LinkedCabinet.cabinet(for: self) == nil ? nil : playedLinked() }
}

/// Tells whether a game with a linked cabinet is played by two in cabinet
/// mode, which has one way to launch a game. The library has a button for each.
@MainActor
protocol LinkedPlayChoosing: AnyObject {
    func playsLinked(_ game: GameDefinition) -> Bool
}

extension GameInfoOverridesStore: LinkedPlayChoosing {
    /// As in the arcade unless the user turned it off.
    func playsLinked(_ game: GameDefinition) -> Bool { overrides(for: game.id).playsLinked ?? true }
}
