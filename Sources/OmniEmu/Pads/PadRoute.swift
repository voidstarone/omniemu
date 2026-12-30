import PlayerControl

/// Where the Mac's pads play.
enum PadPlace: String, Sendable {
    case mac, tv
}

/// Decides that, for everything that listens to the pads.
@MainActor
protocol PadRouting: AnyObject {
    var place: PadPlace { get }
    /// Without a TV there is nothing to choose.
    var isTVThere: Bool { get }
    /// The user's choice, until the TV is gone.
    func move(to place: PadPlace)
}

/// Hears of the games, which count for the choice.
@MainActor
protocol PadRouteFollowing: AnyObject {
    func gameStarted(pid: Int32, at place: PadPlace)
    func gameEnded(at place: PadPlace)
}

/// Hears of the TV app.
@MainActor
protocol PadRouteTVFollowing: PadRouting {
    /// The TV app is open and listens.
    var isTVAppThere: Bool { get set }
    /// Called when the pads went elsewhere.
    var onChange: (() -> Void)? { get set }
}

/// The TV app gets the pads when it opens. A game on the Mac keeps them from
/// it, unless the user chose otherwise.
@MainActor
final class PadRouteImpl: PadRouteTVFollowing, PadRouteFollowing {
    private struct Game {
        let pid: Int32
        /// Games take pads until they are told not to.
        var takesPads = true
    }

    var onChange: (() -> Void)?
    var isTVAppThere = false {
        didSet { if isTVAppThere != oldValue { update() } }
    }
    private(set) var place = PadPlace.mac
    private let player: PlayerTelling
    private var games: [PadPlace: Game] = [:]
    private var chosen: PadPlace?

    init(player: PlayerTelling) {
        self.player = player
    }

    var isTVThere: Bool { isTVAppThere || games[.tv] != nil }

    func move(to place: PadPlace) {
        chosen = place
        update()
    }

    func gameStarted(pid: Int32, at place: PadPlace) {
        games[place] = Game(pid: pid)
        update()
    }

    func gameEnded(at place: PadPlace) {
        games[place] = nil
        update()
    }

    private var usualPlace: PadPlace { games[.tv] == nil && games[.mac] != nil ? .mac : .tv }

    private func update() {
        if !isTVThere { chosen = nil }
        let old = place
        place = isTVThere ? chosen ?? usualPlace : .mac
        for (gamePlace, game) in games where game.takesPads != (gamePlace == place) {
            games[gamePlace]?.takesPads = gamePlace == place
            player.tell(.takesPads(gamePlace == place), toProcess: game.pid)
        }
        if place != old { onChange?() }
    }
}
