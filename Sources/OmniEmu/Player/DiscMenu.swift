import AppKit
import PlayerControl

/// The discs of the game, for when it asks for another one.
final class DiscMenu: LiveMenu {
    static func title(of disc: Int) -> String { String(localized: "Disc \(disc)") }

    init(player: PlayerControlling) { super.init(title: String(localized: "Disc"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        let discs = player.discs
        let next = discs.first { $0 > player.disc ?? 0 } ?? discs.first
        return discs.map { disc in
            let item = ActionItem(Self.title(of: disc)) { [weak player] in player?.insert(disc: disc) }
            item.state = disc == player.disc ? .on : .off
            return item
        } + [.separator(), ActionItem(String(localized: "Next Disc"), key: "d") { [weak player] in
            if let next { player?.insert(disc: next) }
        }]
    }
}
