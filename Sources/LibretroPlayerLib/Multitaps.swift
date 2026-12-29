import PlayerControl

/// The multitaps a console may get for one game. Cores take them when the
/// game starts, not later.
public struct Multitaps: Equatable, Sendable {
    /// How many play without one.
    private static let ports = 2

    /// None where it is to do without.
    private(set) var plugs: [MultitapPlug] = []
    private var plugged = 0

    public init(plugs: [MultitapPlug] = []) {
        self.plugs = plugs.sorted { $0.firstPlayer < $1.firstPlayer }
    }

    /// Whether the console is to do without.
    public var isOff: Bool { plugs.isEmpty }

    /// The last player with a place on the console.
    public var lastPlace: Int {
        if isOff { return Self.ports }
        return plugs.indices.contains(plugged) ? plugs[plugged].firstPlayer - 1 : .max
    }

    /// Plugs in as many as `player` needs to have a place, and returns them.
    mutating func plug(upTo player: Int) -> ArraySlice<MultitapPlug> {
        plugged = plugs.prefix { $0.firstPlayer <= player }.count
        return plugs.prefix(plugged)
    }
}
