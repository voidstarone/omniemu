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

    /// Has the built-in player run the consoles of the cores in `wanted`,
    /// also where another emulator was picked, and leaves those of the cores
    /// in `unwanted` to the emulator that runs them otherwise. Consoles in
    /// neither stay as they are.
    nonisolated static func choosePlayer(
        wanted: [SetupCoreOffer], unwanted: [SetupCoreOffer], in config: inout AppConfig
    ) {
        guard config.emulators.contains(where: { $0.id == BackendID.libretro }) else { return }
        for console in wanted.flatMap(\.consoles) {
            if config.consoleEmulators[console.key] != nil { config.consoleEmulators[console.key] = BackendID.libretro }
            if !config.platforms.contains(where: { $0.key == console.key }) {
                config.platforms.append(PlatformConfig(key: console.key))
            }
        }
        let others = ConsoleEmulatorSelection(picks: [:], emulators: config.emulators.filter { $0.id != BackendID.libretro })
        for console in unwanted.flatMap(\.consoles) where [nil, BackendID.libretro].contains(config.consoleEmulators[console.key]) {
            if let other = others.defaultEmulatorID(for: console.key) { config.consoleEmulators[console.key] = other }
        }
    }
}
