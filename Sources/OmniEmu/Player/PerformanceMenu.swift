import AppKit
import PlayerControl

/// Fast, beautiful or in between, for cores where that makes a difference.
final class PerformanceMenu: LiveMenu {
    init(player: PlayerControlling) { super.init(title: String(localized: "Performance"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        guard let choice = player.performance else { return [] }
        let presets = choice.presets.map { preset in
            let item = ActionItem(preset.title, key: preset.key, modifiers: [.command, .option]) { [weak player] in
                player?.performance?.preset = preset
            }
            item.state = preset == choice.preset ? .on : .off
            return item
        }
        guard let note = choice.effect.note else { return presets }
        return [.sectionHeader(title: note)] + presets
    }
}

private extension PerformancePreset {
    var title: String {
        switch self {
        case .performance: String(localized: "Best Performance")
        case .balanced: String(localized: "Balanced")
        case .quality: String(localized: "Best Quality")
        }
    }

    /// With Command and Option. Q would be macOS's own for quitting.
    var key: String {
        switch self {
        case .performance: "p"
        case .balanced: "b"
        case .quality: "u"
        }
    }
}

private extension PerformanceTuning.Effect {
    /// What the player has to know before choosing.
    var note: String? {
        switch self {
        case .atOnce: nil
        case .atNextStart: String(localized: "Changes the next time you start the game")
        }
    }
}
