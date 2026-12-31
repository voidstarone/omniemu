import Foundation

/// What the Mac shows of a game that is on the TV.
enum MacView: CaseIterable {
    case nothing
    /// The same as the TV.
    case duplicate
    /// The touch screen of a console with two, while the TV shows the other.
    case touchScreen
}

@MainActor
protocol MacViewChoosing: AnyObject {
    /// Those to choose from.
    var macViews: [MacView] { get }
    var macView: MacView { get set }
}

/// Whether the Mac shows the same as the TV, also for the games to come.
@MainActor
protocol DuplicateMemory: AnyObject {
    var showsDuplicate: Bool { get set }
}

@MainActor
final class DuplicateMemoryImpl: DuplicateMemory {
    static let defaultsKey = "TVDuplicateOnMac"
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var showsDuplicate: Bool {
        get { defaults.bool(forKey: Self.defaultsKey) }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }
}

/// Finds the choice for the game that is on the TV.
@MainActor
protocol MacViewFinding: AnyObject {
    /// Nil while there is none.
    var macViewOfTVGame: MacViewChoosing? { get }
}

/// Chooses for the game on the TV or, without one, for the next.
@MainActor
final class MacViewChooserImpl: MacViewChoosing {
    private let games: MacViewFinding
    private let memory: DuplicateMemory

    init(games: MacViewFinding, memory: DuplicateMemory) {
        self.games = games
        self.memory = memory
    }

    var macViews: [MacView] { games.macViewOfTVGame?.macViews ?? [.nothing, .duplicate] }

    var macView: MacView {
        get { games.macViewOfTVGame?.macView ?? (memory.showsDuplicate ? .duplicate : .nothing) }
        set {
            if let game = games.macViewOfTVGame {
                game.macView = newValue
            } else {
                memory.showsDuplicate = newValue == .duplicate
            }
        }
    }
}
