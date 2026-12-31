import Foundation

/// How far a game gets in an emulator. Raw values are those of the tables
/// Scripts/compatibility/update.py makes.
enum CompatibilityLevel: Int, Comparable, Sendable {
    case broken = 1
    /// Stops before there is anything to play.
    case menus
    /// Can be played, but not without trouble, and maybe not to its end.
    case flawed
    case playable
    case perfect

    /// Whether there is a game to speak of.
    var isPlayed: Bool { self >= .flawed }

    static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }
}

/// A list of how single games run in an emulator, bundled with OmniEmu.
struct CompatibilityList: Hashable, Sendable {
    /// "pcsx2" for compatibility-pcsx2.tsv.
    let id: String
    let name: String
    let website: URL
    /// Players rate the games, each on their own computer.
    var isFromPlayers = true

    var resource: String { "compatibility-\(id)" }

    static let pcsx2 = CompatibilityList(id: "pcsx2", name: "PCSX2", website: URL(string: "https://pcsx2.net/compat/")!)
    static let rpcs3 = CompatibilityList(id: "rpcs3", name: "RPCS3", website: URL(string: "https://rpcs3.net/compatibility")!)
    static let shadPS4 = CompatibilityList(
        id: "shadps4", name: "shadPS4", website: URL(string: "https://shadps4.net/compatibility/")!
    )
    static let cemu = CompatibilityList(id: "cemu", name: "Cemu", website: URL(string: "https://compat.cemu.info")!)
    static let xenia = CompatibilityList(
        id: "xenia", name: "Xenia Canary", website: URL(string: "https://github.com/xenia-canary/game-compatibility/issues")!
    )
    static let xemu = CompatibilityList(id: "xemu", name: "xemu", website: URL(string: "https://xemu.app/#compatibility")!)
    /// What MAME says of its own machines.
    static let mame = CompatibilityList(
        id: "mame", name: "MAME", website: URL(string: "https://www.mamedev.org")!, isFromPlayers: false
    )
}

/// How much of a Mac a core needs to keep up with its console.
enum CoreDemand: Sendable {
    case light, heavy, extreme
    /// Its games are for machines from slow to fast.
    case varied
}

/// What to expect of a core before anything is known of the game.
struct CoreExpectation: Sendable, Hashable {
    let level: CompatibilityLevel
    let demand: CoreDemand
    /// Knows single games better.
    var list: CompatibilityList?

    /// For consoles whose emulators have long been done.
    static let mature = CoreExpectation(level: .perfect, demand: .light)
}
