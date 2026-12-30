import Foundation

/// How a game the TV started is doing. The TV asks for it.
enum TVPlayState: Equatable {
    case idle
    /// On its way to this Mac, from 0 to 1.
    case copying(Double)
    case starting
    case playing
    case failed(String)
    /// The game is over; how many coins were put in.
    case spent(String)

    var fields: [String] {
        switch self {
        case .idle: ["idle"]
        case .copying(let fraction): ["copying", String(Int(fraction * 100))]
        case .starting: ["starting"]
        case .playing: ["playing"]
        case .failed(let reason): ["failed", reason]
        case .spent(let bill): ["spent", bill]
        }
    }

    var isBusy: Bool {
        switch self {
        case .copying, .starting, .playing: true
        case .idle, .failed, .spent: false
        }
    }
}

struct TVRunningGame: Equatable {
    let game: GameDefinition
    let pid: Int32
}

/// Starts games for the TV.
@MainActor
protocol TVPlaying: AnyObject {
    var state: TVPlayState { get }
    /// The game the TV plays now.
    var running: TVRunningGame? { get }
    /// Takes the place of the game the TV started before.
    func play(_ game: GameDefinition, on address: String)
}

/// What becomes of those games.
@MainActor
protocol TVPlayRecording: AnyObject {
    func preparing(_ progress: Double?)
    func launched(_ game: TVRunningGame)
    func failed(_ reason: String)
    /// - Parameter bill: nil when nobody put a coin in.
    func ended(coins: ArcadeCoins?)
}

@MainActor
final class TVPlayer: TVPlaying, TVPlayRecording {
    private(set) var state = TVPlayState.idle
    private(set) var running: TVRunningGame?
    private let launchService: GameLaunchService

    init(launchService: GameLaunchService) {
        self.launchService = launchService
    }

    func play(_ game: GameDefinition, on address: String) {
        guard state.isBusy else { return start(game, on: address) }
        launchService.terminateRunningGames()
        launchService.whenIdle { [weak self] in self?.start(game, on: address) }
    }

    private func start(_ game: GameDefinition, on address: String) {
        state = .starting
        let isOnItsWay = launchService.launch(
            game, lightGuns: false, context: .tv(address: address), onFailure: { [weak self] in self?.couldNotStart() }
        )
        if !isOnItsWay { couldNotStart() }
    }

    /// Unless the reason is known already.
    private func couldNotStart() {
        guard state == .starting else { return }
        state = .failed(
            launchService.isBusy
                ? String(localized: "Another game is running on the Mac.") : String(localized: "The game could not start.")
        )
    }

    func preparing(_ progress: Double?) { state = progress.map(TVPlayState.copying) ?? .starting }
    func launched(_ game: TVRunningGame) {
        running = game
        state = .playing
    }

    func failed(_ reason: String) { state = .failed(reason) }

    func ended(coins: ArcadeCoins?) {
        running = nil
        if case .failed = state { return }
        state = coins.map { .spent($0.text) } ?? .idle
    }
}
