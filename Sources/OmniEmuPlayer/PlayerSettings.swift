import Foundation
import LibretroPlayerLib
import PlayerControl

/// What the player's own controls change, kept between games.
@MainActor
protocol PlayerSettings: AnyObject {
    /// Kept per console: scanlines suit a NES but not a Game Boy.
    var filter: PictureFilter { get set }
    /// From 0 to 1.
    var volume: Float { get set }
    /// What players were given to play with, counted from 1; kept per
    /// console. The others go by OmniEmu's settings.
    var devices: [Int: InputDevice] { get set }
    /// The mice players chose for themselves; kept per console like `devices`.
    var mice: [Int: MouseID] { get set }
    /// Of the computer the game runs on; kept per game, as each needs another.
    var speed: ComputerSpeed { get set }
    /// Of a console with several; kept per game, as each puts other things
    /// there. Nil until chosen.
    var screens: ConsoleScreens? { get set }
    /// Kept per console: what a Mac is fast enough for depends on the console
    /// far more than on the game.
    var performance: PerformancePreset { get set }
    /// The same for every game: it depends on the wheel.
    var forceFeedback: ForceFeedback { get set }
    /// The same for every game. Pads shake as on the console until told
    /// otherwise; unlike a wheel, they cannot hurt anybody.
    var vibration: ForceFeedback { get set }
    /// What the speedrun timer waits for; kept per game, as the signs of it
    /// mislead in some.
    var runHolds: Set<RunHold> { get set }
    /// Whether films run as fast as possible; kept per game.
    var forwardsFilms: Bool { get set }
    /// Whether all discs of a game share its timer; kept per game.
    var sharesTimer: Bool { get set }
}

@MainActor
final class PlayerSettingsImpl: PlayerSettings {
    private static let volumeKey = "volume"
    private static let forceFeedbackKey = "forceFeedback"
    private static let vibrationKey = "vibration"

    private let defaults: UserDefaults
    private let filterKey: String
    private let devicesKey: String
    private let miceKey: String
    private let speedKey: String
    private let screensKey: String
    private let performanceKey: String
    private let runHoldsKey: String
    private let filmsKey: String
    private let ownTimerKey: String

    private let usualFilter: PictureFilter

    /// A game in a cabinet looks best on a tube, and has a setting apart.
    /// Whoever plays on the TV is not at the Mac's keyboard, so devices are chosen apart, too,
    /// and so are the screens.
    /// - Parameter discSet: what all discs of the game go by, if it has several.
    init(console: String, game: String, discSet: String?, inCabinet: Bool, onTV: Bool, defaults: UserDefaults) {
        self.defaults = defaults
        filterKey = inCabinet ? "filter.\(console).cabinet" : "filter.\(console)"
        devicesKey = onTV ? "devices.\(console).tv" : "devices.\(console)"
        miceKey = onTV ? "mice.\(console).tv" : "mice.\(console)"
        speedKey = "speed.\(console).\(game)"
        screensKey = onTV ? "screens.\(console).\(game).tv" : "screens.\(console).\(game)"
        performanceKey = "performance.\(console)"
        let allDiscs = "\(console).\(discSet ?? game)"
        runHoldsKey = "runHolds.\(allDiscs)"
        filmsKey = "forwardsFilms.\(allDiscs)"
        ownTimerKey = "timerPerDisc.\(allDiscs)"
        usualFilter = inCabinet ? .crt : .pixels
    }

    var filter: PictureFilter {
        get { defaults.string(forKey: filterKey).flatMap(PictureFilter.init) ?? usualFilter }
        set { defaults.set(newValue.rawValue, forKey: filterKey) }
    }

    var speed: ComputerSpeed {
        get { defaults.string(forKey: speedKey).flatMap(ComputerSpeed.init) ?? .automatic }
        set { defaults.set(newValue == .automatic ? nil : newValue.rawValue, forKey: speedKey) }
    }

    var screens: ConsoleScreens? {
        get { defaults.string(forKey: screensKey).flatMap(ConsoleScreens.init) }
        set { defaults.set(newValue?.rawValue, forKey: screensKey) }
    }

    var performance: PerformancePreset {
        get { defaults.string(forKey: performanceKey).flatMap(PerformancePreset.init) ?? .balanced }
        set { defaults.set(newValue == .balanced ? nil : newValue.rawValue, forKey: performanceKey) }
    }

    var forceFeedback: ForceFeedback {
        get { defaults.string(forKey: Self.forceFeedbackKey).flatMap(ForceFeedback.init) ?? .off }
        set { defaults.set(newValue == .off ? nil : newValue.rawValue, forKey: Self.forceFeedbackKey) }
    }

    var vibration: ForceFeedback {
        get { defaults.string(forKey: Self.vibrationKey).flatMap(ForceFeedback.init) ?? .strong }
        set { defaults.set(newValue == .strong ? nil : newValue.rawValue, forKey: Self.vibrationKey) }
    }

    var runHolds: Set<RunHold> {
        get { defaults.stringArray(forKey: runHoldsKey).map { Set($0.compactMap(RunHold.init)) } ?? RunHold.usual }
        set { defaults.set(newValue == RunHold.usual ? nil : newValue.map(\.rawValue).sorted(), forKey: runHoldsKey) }
    }

    var forwardsFilms: Bool {
        get { defaults.bool(forKey: filmsKey) }
        set { defaults.set(newValue ? true : nil, forKey: filmsKey) }
    }

    var sharesTimer: Bool {
        get { !defaults.bool(forKey: ownTimerKey) }
        set { defaults.set(newValue ? nil : true, forKey: ownTimerKey) }
    }

    var volume: Float {
        get { defaults.object(forKey: Self.volumeKey) == nil ? 1 : defaults.float(forKey: Self.volumeKey) }
        set { defaults.set(newValue, forKey: Self.volumeKey) }
    }

    var devices: [Int: InputDevice] {
        get { read(devicesKey) }
        set { write(newValue, devicesKey) }
    }

    var mice: [Int: MouseID] {
        get { read(miceKey) }
        set { write(newValue, miceKey) }
    }

    private func read<Value: Decodable>(_ key: String) -> [Int: Value] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Int: Value].self, from: $0) } ?? [:]
    }

    private func write(_ values: [Int: some Encodable], _ key: String) {
        defaults.set(values.isEmpty ? nil : try? JSONEncoder().encode(values), forKey: key)
    }
}
