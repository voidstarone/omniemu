import Foundation
import LibretroPlayerLib

/// What the player's own controls change, kept between games.
@MainActor
protocol PlayerSettings: AnyObject {
    /// Kept per console: scanlines suit a NES but not a Game Boy.
    var filter: PictureFilter { get set }
    /// From 0 to 1.
    var volume: Float { get set }
}

@MainActor
final class PlayerSettingsImpl: PlayerSettings {
    private static let volumeKey = "volume"

    private let defaults: UserDefaults
    private let filterKey: String

    init(console: String, defaults: UserDefaults) {
        self.defaults = defaults
        filterKey = "filter.\(console)"
    }

    var filter: PictureFilter {
        get { defaults.string(forKey: filterKey).flatMap(PictureFilter.init) ?? .pixels }
        set { defaults.set(newValue.rawValue, forKey: filterKey) }
    }

    var volume: Float {
        get { defaults.object(forKey: Self.volumeKey) == nil ? 1 : defaults.float(forKey: Self.volumeKey) }
        set { defaults.set(newValue, forKey: Self.volumeKey) }
    }
}
