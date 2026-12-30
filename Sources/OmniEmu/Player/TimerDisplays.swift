import Foundation

/// Whether something is shown with games.
@MainActor
protocol DisplaySwitching: AnyObject {
    var isOn: Bool { get set }
    /// It has a place to be shown in now.
    var isUsable: Bool { get }
}

/// Remembered for all games.
@MainActor
final class DisplaySwitchImpl: DisplaySwitching {
    var onChange: ((_ isOn: Bool) -> Void)?
    var isUsable = true
    private let key: String
    private let defaults: UserDefaults

    init(key: String, defaults: UserDefaults) {
        self.key = key
        self.defaults = defaults
    }

    var isOn: Bool {
        get { defaults.bool(forKey: key) }
        set {
            defaults.set(newValue, forKey: key)
            onChange?(newValue)
        }
    }
}

/// Where the speedrun timer can be seen.
struct TimerDisplays {
    /// The strip below the game, in a window.
    let statusBar: DisplaySwitching
    /// Over the game's picture, while that has the whole screen.
    let overlay: DisplaySwitching
}
