import Foundation

/// Maps `EmulatorConfig` entries to provider instances. Backends register a
/// factory closure in `factories`; adding an emulator means adding a registry
/// entry (or registering one at runtime) without changing dispatch code.
enum EmulatorProviderFactory {
    typealias Factory = @MainActor (EmulatorConfig, Bool, AppPaths) -> EmulatorProvider?

    /// Built-in backend registry, keyed by `EmulatorConfig.id`.
    @MainActor
    private static let factories: [String: Factory] = [
        "mame": { config, recoilOutput, paths in
            MAMEProvider(config: config, recoilOutput: recoilOutput, paths: paths)
        },
        "pcsx2": { config, _, _ in
            PCSX2Provider(config: config)
        },
    ]

    /// Stable backend ids registered at build time, sorted for pickers. The
    /// Preferences window uses this instead of hard-coding backend names.
    @MainActor
    static var backends: [String] {
        factories.keys.sorted()
    }

    @MainActor
    static func make(config: EmulatorConfig, recoilOutput: Bool = false, paths: AppPaths = .defaultPaths()) -> EmulatorProvider? {
        guard let factory = factories[config.id] else {
            NSLog("Unknown emulator id %@ in config; skipping", config.id)
            return nil
        }
        return factory(config, recoilOutput, paths)
    }
}
