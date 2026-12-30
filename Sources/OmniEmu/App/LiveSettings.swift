import Foundation

/// Settings the running services take over as soon as they change. The one
/// exception is the data folders: every store reads its file from there, so
/// the services are built anew for them (`AppDelegate`).
extension LaunchServices {
    @MainActor
    func apply(from previous: AppConfig, to next: AppConfig) {
        applyEmulators(next)
        applyConsoleNames(next)
        library.shownConsoles = next.shownConsoles
        applyArtwork(from: previous, to: next)
        applyGuns(next)
        cabinetController.screenIndex = next.cabinetScreenIndex
        libraryController.systemMappingsProvider = { next.mameMappings ?? MAMEMappingConfig() }
        libraryController.globalPorts = next.mamePortOverrides
        applyCoinPrice(next)
        applySources(from: previous, to: next)
    }

    /// Also to the coin slots of a game that runs.
    @MainActor
    private func applyCoinPrice(_ config: AppConfig) {
        let price = host.coinPricing.price(for: config.coinPrice)
        guard price != coinPrice.price else { return }
        coinPrice.price = price
        host.playerWindows.tellGame(.coinPrice(price.text))
    }

    /// What besides the library starts or reads the emulators' files.
    @MainActor
    private func applyEmulators(_ config: AppConfig) {
        let executables = config.availableExecutables(fs: host.files)
        padLayouts.executables = executables.mapValues(\.path)
        padLayouts.emulatorSelection = config.emulatorSelection
        gameOverlay.menuShortcuts = host.menuShortcuts(for: config)
        if let mame = executables[BackendID.mame] {
            mameSuspension.executable = mame
        }
        cabinetController.mameDirectory = executables[BackendID.mame]?.deletingLastPathComponent()
    }

    @MainActor
    private func applyConsoleNames(_ config: AppConfig) {
        let names = host.consoleNaming.names(for: config)
        library.consoleNames = names
        padLayouts.consoleNames = names
    }

    @MainActor
    private func applyArtwork(from previous: AppConfig, to next: AppConfig) {
        guard AppConfigChanges.artworkLookupChanged(previous, next) else { return }
        metadata.rebuildLookup(for: next)
        guard AppConfigChanges.artworkPreviewsChanged(previous, next) else { return }
        libraryController.reloadArtwork()
        cabinetController.reloadArtwork()
    }

    @MainActor
    private func applyGuns(_ config: AppConfig) {
        gunPipeline.setEnabled(config.gunDaemonEnabled)
        cabinetController.gunDaemonEnabled = config.gunDaemonEnabled
        cursors.configure(pinSystemCursor: config.pinSystemCursor, ignoreRealGunPIDs: config.gunDaemonEnabled)
    }

    @MainActor
    private func applySources(from previous: AppConfig, to next: AppConfig) {
        let rescan = LibraryRescanPolicy.shouldRescan(previous: previous, next: next)
        if AppConfigChanges.gameSourcesChanged(previous, next) || AppConfigChanges.mameLaunchSettingsChanged(previous, next) {
            library.replaceSources(librarySources.make(for: next), rescan: rescan)
        } else if rescan {
            library.scan()
        }
    }
}

extension AppConfig {
    /// Executables of the emulators that can run now, by backend id.
    func availableExecutables(fs: FileSystem) -> [String: URL] {
        Dictionary(
            availableEmulators(fs: fs).map { ($0.id, URL(fileURLWithPath: $0.executable)) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
