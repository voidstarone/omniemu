import Foundation

/// Remembers across launches whether Mamer was left in cabinet mode, so
/// quitting from the cabinet relaunches straight into it.
protocol CabinetModeMemory: AnyObject {
    var wasActive: Bool { get set }
}

/// `UserDefaults`-backed memory: this is app state, not a setting, so it
/// stays out of the user's config file.
final class CabinetModeMemoryImpl: CabinetModeMemory {
    static let key = "CabinetModeActive"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var wasActive: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}
