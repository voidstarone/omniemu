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
}

@MainActor
final class PlayerSettingsImpl: PlayerSettings {
    private static let volumeKey = "volume"

    private let defaults: UserDefaults
    private let filterKey: String
    private let devicesKey: String
    private let miceKey: String
    private let speedKey: String

    private let usualFilter: PictureFilter

    /// A game in a cabinet looks best on a tube, and has a setting apart.
    init(console: String, game: String, inCabinet: Bool, defaults: UserDefaults) {
        self.defaults = defaults
        filterKey = inCabinet ? "filter.\(console).cabinet" : "filter.\(console)"
        devicesKey = "devices.\(console)"
        miceKey = "mice.\(console)"
        speedKey = "speed.\(console).\(game)"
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
