import AppKit
import PlayerControl

/// The speedrun timer and what shows it.
final class TimerMenu: LiveMenu {
    private let displays: TimerDisplays

    init(player: PlayerControlling, displays: TimerDisplays) {
        self.displays = displays
        super.init(title: String(localized: "Timer"), player: player)
    }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        let timer = player.runTimer
        let toggle = ActionItem(timer.toggleTitle, key: "t") { [weak player] in player?.runTimer(!timer.isRunning) }
        // Losing the time of a run takes two modifiers.
        let reset = ActionItem(
            RunTimer.resetTitle, key: "t", modifiers: [.command, .option], isAllowed: { !timer.isAtZero }
        ) { [weak player] in player?.resetRunTimer() }
        return [
            .sectionHeader(title: timer.text), toggle, reset, .separator(),
            item(String(localized: "Show Status Bar"), key: "/", for: displays.statusBar),
            item(String(localized: "Show Timer in Full Screen"), key: "t", modifiers: [.command, .shift], for: displays.overlay),
            .separator(), .sectionHeader(title: String(localized: "Pause Timer")),
        ] + player.runHolds.map { item(for: $0, of: player) } + discItems(for: player)
    }

    private func discItems(for player: PlayerControlling) -> [NSMenuItem] {
        player.sharesTimer.map { isShared in
            let item = ActionItem(String(localized: "Share Timer Between Discs")) { [weak player] in player?.sharesTimer = !isShared }
            item.state = isShared ? .on : .off
            return [.separator(), item]
        } ?? []
    }

    private func item(for hold: RunHold, of player: PlayerControlling) -> NSMenuItem {
        let item = ActionItem(hold.title) { [weak player] in player?.chosenRunHolds.formSymmetricDifference([hold]) }
        item.state = player.chosenRunHolds.contains(hold) ? .on : .off
        return item
    }

    private func item(
        _ title: String, key: String, modifiers: NSEvent.ModifierFlags = .command, for display: DisplaySwitching
    ) -> NSMenuItem {
        let item = ActionItem(title, key: key, modifiers: modifiers, isAllowed: { display.isUsable }) { display.isOn.toggle() }
        item.state = display.isOn ? .on : .off
        return item
    }
}

/// Runs a game's films as fast as possible, or as they were made.
enum FilmItem {
    @MainActor static var title: String { String(localized: "Fast-Forward Cutscenes") }

    /// Nil where films are not noticed.
    @MainActor static func item(for player: PlayerControlling) -> NSMenuItem? {
        player.forwardsFilms.map { isOn in
            let item = ActionItem(title, key: "l") { [weak player] in player?.forwardsFilms = !isOn }
            item.state = isOn ? .on : .off
            return item
        }
    }
}

extension RunTimer {
    static var resetTitle: String { String(localized: "Reset Timer") }

    /// Of what starts it, or stops it while it runs.
    var toggleTitle: String { isRunning ? String(localized: "Stop Timer") : String(localized: "Start Timer") }
}

extension RunHold {
    /// Goes on from "Pause Timer".
    var title: String {
        switch self {
        case .emulatorPause: String(localized: "While OmniEmu Is Paused")
        case .gamePause: String(localized: "On the Game's Pause Screen")
        case .loading: String(localized: "While Loading")
        case .film: String(localized: "During Cutscenes")
        }
    }

    /// Shown beside the time that stands still for it.
    var sign: (symbol: String, description: String) {
        switch self {
        case .emulatorPause, .gamePause: ("pause.fill", String(localized: "Pause"))
        case .loading: ("opticaldisc", String(localized: "Loading"))
        case .film: ("film", String(localized: "Cutscene"))
        }
    }
}
