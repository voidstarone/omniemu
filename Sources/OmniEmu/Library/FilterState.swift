import Foundation

/// Plain description of the active library filter. Shared by the desktop
/// sidebar and the cabinet chip strip; contains no AppKit dependencies.
struct FilterState: Equatable, Sendable {
    /// Legacy single-system selection (cabinet chips, BIOSes row).
    var emulatorID: String?
    var systemKey: String?
    var favoritesOnly: Bool
    var lightGunOnly: Bool
    var search: String

    /// Facet selections: console = platform keys ("ps2", "arcade"), genre =
    /// genre bucket names, controller = `ControllerKind` raw values, players
    /// = `PlayerCount` choices, decade = "1980s" style. Empty set means the facet does not constrain.
    /// Options within a facet OR together; facets AND together.
    var consoles: Set<String>
    var genres: Set<String>
    var controllers: Set<ControllerKind>
    var playerCounts: Set<PlayerCount>
    var decades: Set<String>

    static let all = FilterState()

    /// Whether a console without games fits: any other filter asks for games.
    func admitsEmpty(consoleKey: String) -> Bool {
        self == FilterState(consoles: consoles) && (consoles.isEmpty || consoles.contains(consoleKey))
    }

    init(
        emulatorID: String? = nil,
        systemKey: String? = nil,
        favoritesOnly: Bool = false,
        lightGunOnly: Bool = false,
        search: String = "",
        consoles: Set<String> = [],
        genres: Set<String> = [],
        controllers: Set<ControllerKind> = [],
        playerCounts: Set<PlayerCount> = [],
        decades: Set<String> = []
    ) {
        self.emulatorID = emulatorID
        self.systemKey = systemKey
        self.favoritesOnly = favoritesOnly
        self.lightGunOnly = lightGunOnly
        self.search = search
        self.consoles = consoles
        self.genres = genres
        self.controllers = controllers
        self.playerCounts = playerCounts
        self.decades = decades
    }
}
