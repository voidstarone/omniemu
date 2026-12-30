import Foundation
import PlayerControl

/// Where the built-in player keeps its files. Saves and states are named
/// after the game file, so each console has folders of its own.
struct LibretroPlayerFolders: Sendable {
    let root: URL

    init(paths: AppPaths) {
        root = paths.supportDirectory.appendingPathComponent("Player", isDirectory: true)
    }

    var cores: URL { root.appendingPathComponent("Cores", isDirectory: true) }
    var system: URL { root.appendingPathComponent("System", isDirectory: true) }

    func file(of core: LibretroCoreID) -> URL { cores.appendingPathComponent(core.fileName, isDirectory: false) }

    func saves(for game: GameDefinition) -> URL {
        root.appendingPathComponent("Saves/\(game.consoleKey)", isDirectory: true)
    }

    func states(for game: GameDefinition) -> URL {
        let console = root.appendingPathComponent("States/\(game.consoleKey)", isDirectory: true)
        // The linked boards' core cannot read the states of the usual one.
        return game.isPlayedLinked ? console.appendingPathComponent("Linked", isDirectory: true) : console
    }

    func stateFiles(for game: GameDefinition) -> PlayerStateFiles {
        PlayerStateFiles(directory: states(for: game), game: game.mediaURL)
    }
}

/// Reaches a running OmniEmuPlayer.
@MainActor
protocol PlayerCommandSending {
    func send(_ command: PlayerCommand, to pid: Int32)
}

struct PlayerCommandSenderImpl: PlayerCommandSending {
    let center: DistributedNotificationCenter

    func send(_ command: PlayerCommand, to pid: Int32) { command.send(to: pid, through: center) }
}

/// The overlay's direct actions, for games in the built-in player.
@MainActor
final class LibretroGameControlImpl: RunningGameControlling {
    private let states: PlayerStatesFinding
    private let sender: PlayerCommandSending

    init(states: PlayerStatesFinding, sender: PlayerCommandSending) {
        self.states = states
        self.sender = sender
    }

    func actions(for game: GameDefinition, pid: Int32) -> [RunningGameAction] {
        guard game.emulatorID == BackendID.libretro else { return [] }
        return usableStates(pid) == nil ? [.reset] : [.saveState, .reset]
    }

    func saves(of game: GameDefinition, pid: Int32) -> [GameSave] { usableStates(pid)?.saves ?? [] }

    /// Nil also for a core that has none.
    private func usableStates(_ pid: Int32) -> SavedStateControlling? {
        states.states(ofProcess: pid).flatMap { $0.canUseStates ? $0 : nil }
    }

    func perform(_ action: RunningGameAction, on game: GameDefinition, pid: Int32) {
        switch action {
        case .saveState: states.states(ofProcess: pid)?.saveState()
        case .load(let save): states.states(ofProcess: pid)?.load(save)
        case .reset: sender.send(.reset, to: pid)
        }
    }
}

/// Saves a game's place in the built-in player and continues it. The player
/// quits only once the state is written.
@MainActor
final class LibretroSuspendBackendImpl: GameSuspendBackend {
    private let folders: LibretroPlayerFolders
    private let sender: PlayerCommandSending
    private let finder: SavedStateFinding

    init(
        folders: LibretroPlayerFolders,
        sender: PlayerCommandSending,
        finder: SavedStateFinding
    ) {
        self.folders = folders
        self.sender = sender
        self.finder = finder
    }

    func prepareForLaunch(of game: GameDefinition, resuming state: URL?) -> [String] {
        state == nil ? [] : ["--resume"]
    }

    func launchEnded() {}

    func canSuspend(_ game: GameDefinition) -> Bool {
        let states = LinkedCabinet.cabinet(for: game)?.solo?.states ?? LibretroSystem.system(forConsoleKey: game.consoleKey)?.states
        return states != .never
    }

    func requestSuspend(_ game: GameDefinition, pid: Int32) { sender.send(.suspend, to: pid) }

    /// The player says so itself when it cannot save, and keeps running.
    func cancelRequest() {}

    func savedState(of game: GameDefinition, since date: Date) -> URL? {
        let state = folders.stateFiles(for: game).suspended
        return finder.newestFile(in: folders.states(for: game), since: date) { $0 == state.lastPathComponent }
    }
}
