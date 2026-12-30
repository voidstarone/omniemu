import Foundation
import PlayerControl

/// Tells a running player something.
@MainActor
protocol PlayerTelling: AnyObject {
    func tell(_ message: HostMessage, toProcess pid: Int32)
}

/// What the players' guns do in a game, to look at and to change.
@MainActor
protocol GunLayoutEditing: AnyObject {
    func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout]
    func setGunLayout(_ layout: GunLayout, of gunKey: String, slot: Int, for game: GameDefinition)
}

extension PadLayoutStore: GunLayoutEditing {
    func setGunLayout(_ layout: GunLayout, of gunKey: String, slot: Int, for game: GameDefinition) {
        setBindings(
            layout.bindings, for: .game(id: game.id, consoleKey: gunKey), player: slot, kind: .gun(slot: slot)
        )
    }
}

/// The menu the TV shows over a game: its save states, and what the guns'
/// buttons do.
@MainActor
protocol TVGameMenuing: AnyObject {
    /// Nil when the TV plays nothing, or what it asks for is not there.
    func answer(_ request: TVRequest) async -> [[String]]?
}

@MainActor
final class TVGameMenuImpl: TVGameMenuing {
    /// Until a state the TV asked for has been written.
    private static let patience = 60
    private static let pause = Duration.milliseconds(50)

    private let playing: TVPlaying
    private let states: PlayerStatesFinding
    private let player: PlayerTelling
    private let layouts: GunLayoutEditing
    private let controls: PlayerControlsFinding
    private let settings: [TVGameSettingMaking]
    private let sleep: @MainActor (Duration) async -> Void

    init(
        playing: TVPlaying, states: PlayerStatesFinding, player: PlayerTelling, layouts: GunLayoutEditing,
        controls: PlayerControlsFinding, settings: [TVGameSettingMaking],
        sleep: @escaping @MainActor (Duration) async -> Void
    ) {
        self.playing = playing
        self.states = states
        self.player = player
        self.layouts = layouts
        self.controls = controls
        self.settings = settings
        self.sleep = sleep
    }

    /// `/menu`, `/menu/save`, `/menu/load/<state>`, `/menu/set/<setting>/<choice>` and
    /// `/menu/gun/<slot>/<input>?button=<number>`, or without a number for
    /// the usual button.
    func answer(_ request: TVRequest) async -> [[String]]? {
        guard let running = playing.running else { return nil }
        let path = Array(request.path.dropFirst())
        switch (request.method, path.first, path.count) {
        case ("GET", nil, _):
            return lines(for: running)
        case ("POST", "save", 1):
            guard let game = states.states(ofProcess: running.pid), game.canUseStates else { return nil }
            let isSaved = await save(game)
            return [["said", isSaved ? String(localized: "State Saved") : String(localized: "The state could not be saved.")]]
                + lines(for: running)
        case ("POST", "load", 2):
            guard let game = states.states(ofProcess: running.pid), game.canUseStates,
                  let save = game.saves.first(where: { Self.token(of: $0) == path[1] }) else { return nil }
            game.load(save)
            return lines(for: running)
        case ("POST", "set", 3):
            guard await choose(path[2], for: path[1], in: running) else { return nil }
            return lines(for: running)
        case ("POST", "gun", 3):
            guard let slot = Int(path[1]),
                  change(path[2], ofGun: slot, to: request.query["button"].flatMap(Int.init), in: running) else { return nil }
            return lines(for: running)
        default:
            return nil
        }
    }

    // MARK: - Save states

    private func save(_ game: SavedStateControlling) async -> Bool {
        let before = Set(game.savedStates.map(\.file))
        game.saveState()
        for _ in 0 ..< Self.patience {
            if game.savedStates.contains(where: { !before.contains($0.file) }) { return true }
            await sleep(Self.pause)
        }
        return false
    }

    private static func token(of save: GameSave) -> String {
        switch save {
        case .kept(let state): TVLibrary.token(of: state.file.lastPathComponent)
        case .quick: "quick"
        }
    }

    // MARK: - Settings

    private func settings(of running: TVRunningGame) -> [TVGameSetting] {
        guard let player = controls.controls(ofProcess: running.pid) else { return [] }
        return settings.flatMap { $0.settings(of: player) }
    }

    /// Returns once the game says so too, or false for a choice there is not.
    private func choose(_ token: String, for id: String, in running: TVRunningGame) async -> Bool {
        func setting() -> TVGameSetting? { settings(of: running).first { $0.id == id } }
        guard let choice = setting()?.choices.first(where: { $0.token == token }) else { return false }
        choice.choose()
        for _ in 0 ..< Self.patience where setting()?.chosen != token { await sleep(Self.pause) }
        return true
    }

    private func settingLines(for running: TVRunningGame) -> [[String]] {
        settings(of: running).flatMap { setting in
            [["setting", setting.id, setting.title, setting.value]] + setting.choices.map {
                ["choice", setting.id, $0.token, $0.title, $0.token == setting.chosen ? "1" : "0"]
            }
        }
    }

    // MARK: - Guns

    /// The buttons with a use in this game, by the names on the console's gun.
    private func inputs(of gun: LibretroLightGun) -> [ControllerModelDescriptor.Input] {
        (ConsoleGunCatalog.gun(forKey: gun.key)?.model.controls.flatMap(\.inputs) ?? [])
            .filter { gun.playsWith(input: $0.id) }
    }

    /// The button does only this from then on, as in the Controls pane.
    private func change(_ input: String, ofGun slot: Int, to button: Int?, in running: TVRunningGame) -> Bool {
        guard let gun = LibretroLightGun.gun(for: running.game), inputs(of: gun).contains(where: { $0.id == input }),
              let old = layouts.gunLayouts(of: gun.key, for: running.game)[slot] else { return false }
        var bindings = old.bindings
        if let button {
            guard let pressed = GunPadButton.allCases.first(where: { $0.rawButton == button }) else { return false }
            for other in bindings.keys { bindings[other]?.removeAll { $0 == .control(pressed.control) } }
            bindings[input] = [.control(pressed.control)]
        } else {
            bindings[input] = GunLayout.standard(gun.key).bindings[input]
        }
        layouts.setGunLayout(GunLayout(bindings: bindings), of: gun.key, slot: slot, for: running.game)
        player.tell(.gunButtons(gun.buttonTexts(layouts.gunLayouts(of: gun.key, for: running.game))), toProcess: running.pid)
        return true
    }

    // MARK: - What the TV reads

    private func lines(for running: TVRunningGame) -> [[String]] {
        stateLines(states.states(ofProcess: running.pid)) + settingLines(for: running) + gunLines(for: running.game)
    }

    private func stateLines(_ game: SavedStateControlling?) -> [[String]] {
        guard let game, game.canUseStates else { return [["states", "none"]] }
        return [["states", "usable"]] + game.saves.map { ["state", Self.token(of: $0), $0.title] }
    }

    private func gunLines(for game: GameDefinition) -> [[String]] {
        guard let gun = LibretroLightGun.gun(for: game) else { return [] }
        let inputs = inputs(of: gun)
        return layouts.gunLayouts(of: gun.key, for: game).sorted { $0.key < $1.key }.flatMap { slot, layout in
            inputs.map { input in
                let buttons = layout.buttons(for: input.id).map(\.label).joined(separator: ", ")
                return ["gun", String(slot), input.id, input.label, buttons.isEmpty ? "–" : buttons]
            }
        }
    }
}
