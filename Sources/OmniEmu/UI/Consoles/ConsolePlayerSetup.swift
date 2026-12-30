import Foundation

/// Gets a console's games to run in the built-in player, from the place its
/// games would be in the library.
@MainActor
protocol ConsolePlayerSetup: AnyObject {
    /// The steps to playing; nil when the built-in player cannot run the
    /// console.
    func guide(for console: ConsoleCatalog.Console) async -> PlatformPlayerGuide?
    func perform(_ action: PlatformPlayerGuide.Action, for console: ConsoleCatalog.Console)
    func addBIOS(_ files: [URL], for console: ConsoleCatalog.Console)
    /// Opens the settings for what runs the console's games.
    func showEmulators(for console: ConsoleCatalog.Console)
    /// Runs `handler` whenever a guide may have changed.
    func observe(_ handler: @escaping @MainActor () -> Void)
}

@MainActor
final class ConsolePlayerSetupImpl: ConsolePlayerSetup {
    private let cores: LibretroCoreStore
    /// Looks at the disk, so it is called off the main actor.
    private let isCoreInstalled: @Sendable (LibretroCoreID) -> Bool
    private let bios: PlatformBIOSLoading
    private let platforms: BuiltInPlayerChoosing
    private let chooseBIOS: (_ message: String) -> [URL]
    private let openSettings: (_ consoleKey: String) -> Void

    init(
        cores: LibretroCoreStore,
        isCoreInstalled: @escaping @Sendable (LibretroCoreID) -> Bool,
        bios: PlatformBIOSLoading,
        platforms: BuiltInPlayerChoosing,
        chooseBIOS: @escaping (_ message: String) -> [URL],
        openSettings: @escaping (_ consoleKey: String) -> Void
    ) {
        self.cores = cores
        self.isCoreInstalled = isCoreInstalled
        self.bios = bios
        self.platforms = platforms
        self.chooseBIOS = chooseBIOS
        self.openSettings = openSettings
    }

    func guide(for console: ConsoleCatalog.Console) async -> PlatformPlayerGuide? {
        guard let system = LibretroSystem.system(forConsoleKey: console.key) else { return nil }
        let isInstalled = await BackgroundDiskWork.value { [isCoreInstalled, core = system.core] in isCoreInstalled(core) }
        let state: PlatformCore.State = if isInstalled {
            .installed
        } else if cores.isInstalling(system.core) {
            .downloading
        } else {
            cores.failure(of: system.core).map(PlatformCore.State.failed) ?? .missing
        }
        let files = await bios.loadBIOS(for: console.key)
        // Often the user has it already.
        if state == .installed, let files, !files.isReady {
            bios.searchOnce(consoleKey: console.key, gameFolders: platforms.gameFolders(of: console.key))
        }
        return PlatformPlayerGuide(
            platform: console.title,
            core: PlatformCore(name: system.core.displayName, credit: system.core.credit, state: state),
            bios: files,
            isInUse: platforms.usesBuiltInPlayer(console.key)
        )
    }

    func perform(_ action: PlatformPlayerGuide.Action, for console: ConsoleCatalog.Console) {
        switch action {
        case .downloadCore:
            // With an emulator of the user's in charge, it stays so until
            // they switch.
            if !platforms.isRunnable(console.key) { platforms.useBuiltInPlayer(for: console.key) }
            LibretroSystem.system(forConsoleKey: console.key).map { cores.install($0.core) }
        case .searchBIOS:
            bios.search(consoleKey: console.key, gameFolders: platforms.gameFolders(of: console.key))
        case .chooseBIOS:
            addBIOS(chooseBIOS(String(localized: "Choose your \(console.title) BIOS file, or the folder it is in")), for: console)
        case .usePlayer:
            platforms.useBuiltInPlayer(for: console.key)
        }
    }

    func addBIOS(_ files: [URL], for console: ConsoleCatalog.Console) {
        bios.add(files, consoleKey: console.key)
    }

    func showEmulators(for console: ConsoleCatalog.Console) { openSettings(console.key) }

    func observe(_ handler: @escaping @MainActor () -> Void) {
        cores.addObserver(handler)
        bios.observeBIOS(handler)
    }
}

/// Which consoles the built-in player runs.
@MainActor
protocol BuiltInPlayerChoosing: AnyObject {
    func usesBuiltInPlayer(_ consoleKey: String) -> Bool
    /// The console is set up and some emulator runs it.
    func isRunnable(_ consoleKey: String) -> Bool
    /// Sets the console up as well when it is not.
    func useBuiltInPlayer(for consoleKey: String)
    func gameFolders(of consoleKey: String) -> [String]
}

/// Goes by the settings, and changes them.
@MainActor
final class BuiltInPlayerChooserImpl: BuiltInPlayerChoosing {
    private let application: URL
    private let currentConfig: () -> AppConfig?
    private let applyConfig: (AppConfig) -> Void

    /// `application` is the running OmniEmu.app.
    init(application: URL, currentConfig: @escaping () -> AppConfig?, applyConfig: @escaping (AppConfig) -> Void) {
        self.application = application
        self.currentConfig = currentConfig
        self.applyConfig = applyConfig
    }

    func usesBuiltInPlayer(_ consoleKey: String) -> Bool {
        isRunnable(consoleKey) && currentConfig()?.emulatorSelection.emulatorID(for: consoleKey) == BackendID.libretro
    }

    func isRunnable(_ consoleKey: String) -> Bool {
        currentConfig()?.emulatorSelection.runnablePlatforms.contains { $0.key == consoleKey } ?? false
    }

    func useBuiltInPlayer(for consoleKey: String) {
        guard var config = currentConfig() else { return }
        let draft = PlatformsDraft(application: application)
        draft.load(platforms: config.platforms, emulators: config.emulators, picks: config.consoleEmulators, storage: config.storage)
        guard draft.addPlatform(consoleKey) else { return }
        draft.pickBuiltInPlayer()
        config.platforms = draft.platforms
        config.emulators = draft.emulators
        config.consoleEmulators = draft.picks
        config.disabledEmulatorIDs.removeAll { $0 == BackendID.libretro }
        applyConfig(config)
    }

    func gameFolders(of consoleKey: String) -> [String] {
        guard let config = currentConfig() else { return [] }
        return config.platforms.first { $0.key == consoleKey }?.gameFolders(in: config.storage) ?? []
    }
}
