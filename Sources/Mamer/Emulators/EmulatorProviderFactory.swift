import Foundation

/// Maps `EmulatorConfig` entries to provider instances. Backends register a
/// factory closure in `factories`; adding an emulator means adding a registry
/// entry (or registering one at runtime) without changing dispatch code.
enum EmulatorProviderFactory {
    typealias Factory = @MainActor (EmulatorConfig, Bool, AppPaths, Bool, MAMEMappingConfig?, [Int: GunCalibrationConfig]?, MAMEGameMappingStore) -> EmulatorProvider?

    /// Built-in backend registry, keyed by `EmulatorConfig.id`.
    @MainActor
    private static let factories: [String: Factory] = [
        "mame": { config, recoilOutput, paths, allowCategoryDownload, mameMappings, gunCalibration, gameMappings in
            MAMEProvider(config: config, recoilOutput: recoilOutput, paths: paths, allowCategoryDownload: allowCategoryDownload, mameMappings: mameMappings, gunCalibration: gunCalibration, gameMappings: gameMappings)
        },
        "pcsx2": { config, _, _, _, _, _, _ in
            PCSX2Provider(config: config)
        },
        "duckstation": { config, _, _, _, _, _, _ in
            DuckStationProvider(config: config)
        },
        "rpcs3": { config, _, _, _, _, _, _ in
            RPCS3Provider(config: config)
        },
        "retroarch": { config, _, _, _, _, _, _ in
            RetroArchProvider(config: config)
        },
    ]

    /// Stable backend ids registered at build time, sorted for pickers. The
    /// Preferences window uses this instead of hard-coding backend names.
    @MainActor
    static var backends: [String] {
        factories.keys.sorted()
    }

    /// The single registry of backend ids and display names. Picker UIs and
    /// name lookups read from here; adding a backend means editing only the
    /// `factories` table plus this list.
    static let knownBackends: [(id: String, displayName: String)] = [
        ("mame", "MAME"),
        ("pcsx2", "PCSX2"),
        ("duckstation", "DuckStation"),
        ("rpcs3", "RPCS3"),
        ("retroarch", "RetroArch"),
    ]

    @MainActor
    static func make(
        config: EmulatorConfig,
        recoilOutput: Bool = false,
        paths: AppPaths = .defaultPaths(),
        allowCategoryDownload: Bool = true,
        mameMappings: MAMEMappingConfig? = nil,
        gunCalibration: [Int: GunCalibrationConfig]? = nil,
        gameMappings: MAMEGameMappingStore = MAMEGameMappingStore()
    ) -> EmulatorProvider? {
        guard let factory = factories[config.id] else {
            NSLog("Unknown emulator id %@ in config; skipping", config.id)
            return nil
        }
        return factory(config, recoilOutput, paths, allowCategoryDownload, mameMappings, gunCalibration, gameMappings)
    }
}
