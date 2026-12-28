import Foundation

/// Folds the assistant's choices into the config. Pure so the mapping is
/// testable without UI.
enum SetupSelection {
    /// Splits the detected backends by the user's current checkbox state.
    /// Only emulators the user saw and unchecked are disabled, so a backend
    /// installed later is still picked up by auto-detection.
    nonisolated static func choices(
        detected: [(id: String, config: EmulatorConfig?)],
        unchecked: Set<String>
    ) -> (selected: [EmulatorConfig], disabledIDs: [String]) {
        var selected: [EmulatorConfig] = []
        var disabledIDs: [String] = []
        for entry in detected {
            guard let config = entry.config else { continue }
            if unchecked.contains(entry.id) {
                disabledIDs.append(entry.id)
            } else {
                selected.append(config)
            }
        }
        return (selected, disabledIDs)
    }

    /// Keeps the selected emulator configs, records detected-but-unchecked
    /// backends as disabled so auto-detection does not resurrect them,
    /// turns the light gun pipeline on when set up, and marks setup
    /// complete so the assistant never shows again. Skipping light guns leaves
    /// the saved light gun setting alone.
    nonisolated static func apply(
        base: AppConfig,
        selected: [EmulatorConfig],
        disabledIDs: [String],
        lightGunsEnabled: Bool = false
    ) -> AppConfig {
        var config = base
        // On first launch the platforms are those of everything detected.
        if !base.setupCompleted { config.platforms = [] }
        config.emulators = selected
        config.adoptFolders()
        config.disabledEmulatorIDs = Array(Set(config.disabledEmulatorIDs).union(disabledIDs)).sorted()
        if lightGunsEnabled {
            config.gunDaemonEnabled = true
        }
        config.setupCompleted = true
        return config
    }

    /// Has the built-in player run the consoles of the ticked cores. A core
    /// the user opted into takes its consoles over; one that was ticked from
    /// the start only takes those no other emulator finds games for.
    nonisolated static func pickPlayer(for cores: [SetupCoreOffer], in config: inout AppConfig) {
        guard config.emulators.contains(where: { $0.id == BackendID.libretro }) else { return }
        let others = config.emulators.filter { $0.id != BackendID.libretro }
            .compactMap { EmulatorBackend.backend(id: $0.id) }
        for offer in cores {
            for console in offer.optional {
                let isFree = config.consoleEmulators[console.key] == nil
                    && !others.contains { $0.runsUnpicked(console.key) }
                guard offer.isOptIn || isFree else { continue }
                config.consoleEmulators[console.key] = BackendID.libretro
                if !config.platforms.contains(where: { $0.key == console.key }) {
                    config.platforms.append(PlatformConfig(key: console.key))
                }
            }
        }
    }
}
