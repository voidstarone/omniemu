import Foundation
import PlayerControl

/// The built-in player: runs games in libretro cores through the
/// bundled OmniEmuPlayer, with no emulator to install. Scans directories for
/// games, plain or zipped; one folder can hold several consoles' games.
@MainActor
final class LibretroProvider: EmulatorProvider {
    nonisolated static let builtInName = String(localized: "Built-in Player")

    /// What can be dragged in for a console.
    nonisolated static func imports(for system: LibretroSystem) -> MediaImportRule {
        MediaImportRule(
            extensions: extensions(of: [system]).union(system.scannedTypes),
            folders: system.takesWholeFolders || !system.entryFiles.isEmpty
        )
    }

    private nonisolated static func extensions(of systems: [LibretroSystem]) -> Set<String> {
        systems.reduce(into: ["zip"]) { $0.formUnion($1.extensions) }
    }

    let id = BackendID.libretro
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning
    private let identifier: LibretroGameIdentifying
    private let cores: LibretroCoreStore
    private let firmware: LibretroFirmwareStore
    /// What it runs, and which of those the user picked it for.
    private let systems: [LibretroSystem]
    private let pickedSystems: [LibretroSystem]
    /// By console key: consoles whose games the general scan misses.
    private let scanners: [String: ConsoleGameScanning]
    /// Game databases by console key.
    private let gameFacts: [String: GameFactsSource]

    init(
        config: EmulatorConfig,
        folders: LibretroPlayerFolders,
        cores: LibretroCoreStore,
        firmware: LibretroFirmwareStore,
        fs: FileSystem,
        mediaScanner: MediaScanning,
        systems: [LibretroSystem] = LibretroSystem.all,
        pickedConsoles: [PickedConsole] = [],
        storage: ConsoleStorage? = nil,
        identifier: LibretroGameIdentifying,
        scanners: [String: ConsoleGameScanning],
        gunLayouts: GunLaunchLayouts? = nil,
        controllers: ControllerChoosing? = nil,
        padLayouts: PadLaunchLayouts? = nil,
        gameFacts: [String: GameFactsSource] = [:],
        preparations: [String: LibretroLaunchPreparing] = [:],
        resuming: GameResuming? = nil,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String],
        language: String? = nil,
        coinPrice: CoinPriceReading? = nil
    ) {
        self.gameFacts = gameFacts
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.cores = cores
        self.firmware = firmware
        self.systems = systems
        pickedSystems = LibretroSystem.systems(forConsoleKeys: pickedConsoles.map(\.key))
        self.identifier = identifier
        self.mediaScanner = mediaScanner
        self.scanners = scanners
        self.launcher = LibretroLauncher(
            config: config,
            storage: storage,
            folders: folders,
            cores: cores,
            firmware: firmware,
            fs: fs,
            gunLayouts: gunLayouts,
            controllers: controllers,
            padLayouts: padLayouts,
            preparations: preparations,
            resuming: resuming,
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment,
            language: language,
            coinPrice: coinPrice
        )
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        let search = Search(
            directories: mediaDirectories, scanner: mediaScanner, identifier: identifier,
            systems: systems, picked: pickedSystems, scanners: scanners
        )
        Task {
            let games = await search.run().map {
                Self.game(id: id, found: $0, facts: $0.facts ?? gameFacts[$0.console.key]?.facts(fileName: $0.media.name))
            }
            // Fetched now so the first launch does not have to wait.
            for core in Set(games.flatMap(LibretroRunChoice.cores)) {
                cores.install(core)
            }
            completion(games)
            // Reading a folder of BIOS files off a network drive can take
            // longer than a scan may, so it follows the list.
            BackgroundDiskWork.run({ [mediaDirectories, firmware, systems] in
                for system in systems where games.contains(where: { $0.consoleKey == system.console.key }) {
                    firmware.collect(for: system, near: mediaDirectories.map {
                        URL(fileURLWithPath: ($0.path as NSString).expandingTildeInPath, isDirectory: true)
                    })
                }
            }, then: { _ in })
        }
    }

    /// One look through the folders. Walking them and reading zip listings
    /// costs disk (often network) I/O, so it runs off the main actor.
    private struct Search: Sendable {
        let directories: [MediaDirectoryConfig]
        let scanner: MediaScanning
        let identifier: LibretroGameIdentifying
        let systems: [LibretroSystem]
        let picked: [LibretroSystem]
        let scanners: [String: ConsoleGameScanning]

        func run() async -> [FoundGame] {
            let files = await BackgroundDiskWork.value(general)
            var own: [FoundGame] = []
            for system in systems {
                guard let scanner = scanners[system.console.key] else { continue }
                // Another platform's folder holds none of its games.
                let folders = directories.filter { $0.group == nil || $0.group == system.console.key }
                own += await scanner.games(in: folders) {
                    system.scannedTypes.contains($0.url.pathExtension.lowercased()) || self.system(of: $0) == system
                }.map {
                    FoundGame(
                        console: system.console, media: $0.media, title: $0.title, serial: $0.serial,
                        setName: $0.setName, facts: $0.facts
                    )
                }
            }
            // A game kept both zipped and plain lists once. Which copy of a
            // set does, and which volume's, the library knows.
            var seen = Set<[String?]>()
            return (files + own).filter {
                $0.setName != nil || seen.insert([
                    LibretroProvider.shortName(of: $0.media, console: $0.console), LibraryVolumeTracker.volumeRoot($0.media.url.path),
                ]).inserted
            }
        }

        private func general() -> [FoundGame] {
            scanner.scan(
                directories: directories.filter { $0.group.flatMap { scanners[$0] } == nil },
                extensions: LibretroProvider.extensions(of: systems.filter { scanners[$0.console.key] == nil }),
                label: LibretroProvider.builtInName,
                directoryKind: "media",
                subfolders: SubfolderScan(depth: SubfolderScan.unpackedArchiveDepth) { $0.lastPathComponent.lowercased() == "bios" }
            )
            .compactMap { media in
                // Among all of them, so that a type two consoles share
                // does not pass for the general scan's.
                guard let system = system(of: media), scanners[system.console.key] == nil else { return nil }
                return FoundGame(console: system.console, media: media)
            }
        }

        /// A type several consoles share, in a folder that names none: among
        /// the user's own picks it may still be clear.
        private func system(of media: ScannedMedia) -> LibretroSystem? {
            identifier.system(of: media.url, group: media.directory.group, among: systems)
                ?? identifier.system(of: media.url, group: media.directory.group, among: picked)
        }
    }

    private struct FoundGame: Sendable {
        let console: ConsoleCatalog.Console
        let media: ScannedMedia
        /// As the game itself tells them; nil when it does not.
        var title: String?
        var serial: String?
        var setName: String?
        var facts: GameFacts?
    }

    /// The console keeps the NES and Game Boy "Tetris" apart.
    private nonisolated static func shortName(of media: ScannedMedia, console: ConsoleCatalog.Console) -> String {
        "\(console.key)/\(media.name)"
    }

    private static func game(id: String, found: FoundGame, facts: GameFacts?) -> GameDefinition {
        let media = found.media
        let console = found.console
        let bare = FileNameTags.removing(from: media.name)
        let title = facts?.title ?? found.title ?? (bare.isEmpty ? media.name : bare)
        return GameDefinition(
            shortName: found.setName.map { "\(console.key)/\($0)" } ?? shortName(of: media, console: console),
            title: title,
            year: facts?.year,
            publisher: facts?.publisher,
            systemKey: "\(id):\(console.key)",
            systemTitle: console.title,
            emulatorID: id,
            mediaURL: media.url,
            serial: facts?.serial ?? found.serial,
            launchName: found.setName,
            consoleKey: console.key,
            consoleTitle: console.title,
            isLightGun: facts?.isLightGun ?? LightGunCatalog.isLightGun(consoleKey: console.key, title: title),
            cloneOf: facts?.cloneOf,
            cloneOfTitle: facts?.cloneOfTitle,
            genre: facts?.genre,
            controls: facts?.controls ?? [],
            buttons: facts?.buttons ?? 0,
            players: facts?.players,
            playerLimit: facts?.playerLimit,
            coinSwitches: facts?.coinSwitches
        )
    }
}

/// Which core runs a game: its console's, or the one that links two boards.
enum LibretroRunChoice {
    /// Nil when one board serves everyone.
    static func linkedCabinet(for game: GameDefinition) -> LinkedCabinet? {
        game.isPlayedLinked ? LinkedCabinet.cabinet(for: game) : nil
    }

    /// The cabinet whose core plays the game even on one board.
    private static func soloCabinet(for game: GameDefinition) -> LinkedCabinet? {
        LinkedCabinet.cabinet(for: game).flatMap { $0.solo == nil ? nil : $0 }
    }

    static func core(for game: GameDefinition) -> LibretroCoreID? {
        (linkedCabinet(for: game) ?? soloCabinet(for: game))?.core ?? LibretroSystem.system(forConsoleKey: game.consoleKey)?.core
    }

    /// Every core the game may be launched with.
    static func cores(for game: GameDefinition) -> [LibretroCoreID] {
        [game, game.linkedVariant].compactMap { $0.flatMap(core) }
    }
}

/// Starts OmniEmuPlayer with the core for the game.
@MainActor
final class LibretroLauncher: LaunchReadinessChecking, CoinAcceptingLauncher, StreamingLauncher {
    /// What only the game being launched gets.
    @MainActor
    private final class LaunchTray {
        /// From the cabinet.
        var coins = 0
        /// The TV it is played on.
        var tvAddress: String?
    }

    private let tray = LaunchTray()
    private let launcher: ProcessGameLauncher
    private let cores: LibretroCoreStore
    private let firmware: LibretroFirmwareStore
    /// By console key: consoles whose cores want more than options.
    private let preparations: [String: LibretroLaunchPreparing]

    var isRunning: Bool { launcher.isRunning }
    var launchedPID: Int32? { launcher.launchedPID }
    var onTermination: (() -> Void)? {
        get { launcher.onTermination }
        set { launcher.onTermination = newValue }
    }

    init(
        config: EmulatorConfig,
        storage: ConsoleStorage?,
        folders: LibretroPlayerFolders,
        cores: LibretroCoreStore,
        firmware: LibretroFirmwareStore,
        fs: FileSystem,
        gunLayouts: GunLaunchLayouts?,
        controllers: ControllerChoosing?,
        padLayouts: PadLaunchLayouts?,
        preparations: [String: LibretroLaunchPreparing],
        resuming: GameResuming?,
        processLauncher: ProcessLaunching,
        inheritedEnvironment: [String: String],
        language: String?,
        coinPrice: CoinPriceReading?
    ) {
        self.cores = cores
        self.firmware = firmware
        self.preparations = preparations
        let tray = tray
        launcher = ProcessGameLauncher(
            executable: config.executable,
            label: LibretroProvider.builtInName,
            buildArguments: { game, lightGuns in
                guard let system = LibretroSystem.system(forConsoleKey: game.consoleKey),
                      let core = LibretroRunChoice.core(for: game).flatMap(cores.installedCore) else { return [] }
                let gun = Self.gun(for: game, lightGuns: lightGuns)
                let entry = Self.entryFile(of: game, system: system, fs: fs)
                let solo = LinkedCabinet.cabinet(for: game)?.solo
                let players = Self.players(of: game, system: system, gun: gun, layouts: padLayouts, executable: config.executable)
                // Guns are plugged in where the EyeToy would be.
                let sensing = gun != nil ? nil : system.capture.flatMap { support in
                    (padLayouts?.captureChoice(support.kind) ?? .automatic).source.map { (support, $0) }
                }
                let options = (solo?.options ?? system.options).merging(LibretroPadLayouts.options(for: players)) { $1 }
                    .merging(sensing?.0.options ?? [:]) { $1 }
                let devices = system.devices.merging(Self.devices(system: system, game: game, controllers: controllers)) { _, own in own }
                return ["--core", core.path, "--game", entry.path]
                    + ["--saves", folders.saves(for: game).path, "--states", folders.states(for: game).path]
                    + ["--system", folders.system.path, "--console", game.consoleKey]
                    + ["--players", String(Self.playerCount(of: game))]
                    + Self.multitapArguments(for: game, system: system, hasGun: gun != nil, layouts: padLayouts)
                    + Self.startArguments(for: system)
                    + (LibretroRunChoice.core(for: game)?.performance.map { [PerformanceTuning.option, $0.name] } ?? [])
                    + (game.discSetName.map { [DiscSet.option, $0] } ?? [])
                    + game.discs(startingFrom: entry).sorted { $0.key < $1.key }
                    .flatMap { [DiscSet.discOption, "\($0.key)=\($0.value.path)"] }
                    // The file a folder is opened by does not name the game,
                    // nor does the file of a DOS game or a ROM set.
                    + (entry == game.mediaURL && system.launchFiles == nil && system.setLookup == nil ? [] : ["--title", game.title])
                    + Self.setArguments(
                        for: game, system: system, folders: config.mediaDirectories, storage: storage, systemFolder: folders.system
                    )
                    + (solo?.startsDisc == true ? ["--set-disc"] : [])
                    + (LibretroRunChoice.linkedCabinet(for: game)?.arguments ?? [])
                    + (ArcadeCabinet.art(for: game).map {
                        ["--cabinet", $0] + (game.coinSwitches.map { ["--coin-switches", String($0)] } ?? [])
                            + (coinPrice.map { ["--coin-price", $0.price.text] } ?? [])
                            + (game.marqueeText.map { ["--marquee", $0] } ?? [])
                    } ?? [])
                    + (tray.tvAddress.map { [TVStream.option, $0] } ?? [])
                    + (tray.coins > 0 ? ["--coins", String(tray.coins)] : [])
                    + (system.hasShortSaves ? ["--short-saves"] : [])
                    + (gun?.arguments ?? [])
                    + LibretroLightGun.portArguments(
                        devices: devices.merging(gun?.devices ?? [:]) { _, gun in gun },
                        options: options.merging(gun?.options ?? [:]) { _, gun in gun }
                    )
                    + (gun.map {
                        $0.buttonArguments(gunLayouts?.gunLayouts(of: $0.key, for: game) ?? GunLayout.standards($0.key))
                    } ?? [])
                    + LibretroPadLayouts.arguments(for: players, core: LibretroRunChoice.core(for: game))
                    + MouseOption.arguments(for: padLayouts?.mice ?? [:])
                    + (sensing.map { $1.arguments(for: $0.kind) } ?? [])
                    + Self.stateArguments(solo?.states ?? system.states)
                    + (language.map(PlayerLanguage.arguments) ?? [])
            },
            resuming: resuming,
            processLauncher: processLauncher,
            inheritedEnvironment: inheritedEnvironment
        )
    }

    /// Cabinet mode asks for guns in every game; only a gun game may lose
    /// its second pad to one.
    private static func gun(for game: GameDefinition, lightGuns: Bool) -> LibretroLightGun? {
        lightGuns ? LibretroLightGun.gun(for: game) : nil
    }

    private static func stateArguments(_ states: StateSupport) -> [String] {
        states == .always ? [] : [StateSupport.option, states.rawValue]
    }

    private static func startArguments(for system: LibretroSystem) -> [String] {
        (system.launchFiles.map { [LaunchFileKind.option, $0.rawValue] } ?? [])
            + (system.keyboard == .gamepad ? [] : [KeyboardRole.option, system.keyboard.rawValue])
            + (system.speedControl.map { [SpeedControl.option, $0.rawValue] } ?? [])
            + (system.screenControl.map { [ScreenControl.option, $0.rawValue] } ?? [])
            + (system.discActivity.map { [DiscActivityKind.option, $0.rawValue] } ?? [])
    }

    /// For a core that finds games by set name: the set, and where it may
    /// find that and the sets it needs. Only the player looks there.
    private static func setArguments(
        for game: GameDefinition, system: LibretroSystem, folders: [MediaDirectoryConfig], storage: ConsoleStorage?, systemFolder: URL
    ) -> [String] {
        guard let lookup = system.setLookup else { return [] }
        let key = system.console.key
        let configured = folders.filter { $0.group == key }.map { ($0.path as NSString).expandingTildeInPath }
        let own = storage.map { storage in
            [storage.games(of: key), storage.support(of: key)] + lookup.supportConsoleKeys.map(storage.support)
        } ?? []
        // Where a game dropped on OmniEmu, or in a folder inside the user's, is.
        let beside = system.isArcade ? [] : [game.mediaURL.deletingLastPathComponent().path]
        let firmware = system.firmware.map { systemFolder.appendingPathComponent($0.fileName).deletingLastPathComponent().path }
        var seen = Set<String>()
        // Only an arcade's own scan names the sets.
        let set = system.isArcade ? game.launchName : game.mediaURL.deletingPathExtension().lastPathComponent.lowercased()
        return ["--set", set]
            + (beside + configured + own.map(\.path) + firmware).filter { seen.insert($0).inserted }.flatMap { ["--set-folder", $0] }
    }

    /// The player opens files, but some games are folders.
    private static func entryFile(of game: GameDefinition, system: LibretroSystem, fs: FileSystem) -> URL {
        func exists(_ item: String) -> Bool { fs.fileExists(atPath: game.mediaURL.appendingPathComponent(item).path) }
        if !system.openFolderParts.isEmpty, system.openFolderParts.allSatisfy(exists) { return game.mediaURL }
        return system.entryFiles.first(where: exists).map(game.mediaURL.appendingPathComponent) ?? game.mediaURL
    }

    /// As many as the console takes, whatever is known of the game. Arcade
    /// machines have no console: there it is the game's own number.
    private static func playerCount(of game: GameDefinition) -> Int {
        let most = PadEmulator.emulator(id: BackendID.libretro, consoleKey: game.consoleKey)?.playerCount ?? 1
        guard game.consoleKey == MAMELauncher.arcadeConsoleKey else { return most }
        return max(1, min(most, game.players ?? most))
    }

    /// How the player may plug multitaps in; it does once somebody needs one.
    /// `players` has no say: metadata often puts games for four down as for two.
    private static func multitapArguments(
        for game: GameDefinition, system: LibretroSystem, hasGun: Bool, layouts: PadLaunchLayouts?
    ) -> [String] {
        guard !hasGun, !system.multitaps.isEmpty,
              let policy = PadEmulator.emulator(id: BackendID.libretro, consoleKey: game.consoleKey)?.multitaps[game.consoleKey]
        else { return [] }
        let state = policy.state(
            choice: layouts?.multitapChoice(for: game), players: [system.multitaps[0].firstPlayer],
            isSupported: game.playerLimit.map { $0 > 2 }, isLightGun: game.isLightGun
        )
        guard state == .plugged else { return [MultitapPlug.option, MultitapPlug.off] }
        return system.multitaps.flatMap(\.arguments)
    }

    /// Everyone whose pad or keyboard has a layout.
    private static func players(
        of game: GameDefinition, system: LibretroSystem, gun: LibretroLightGun?, layouts: PadLaunchLayouts?, executable: String
    ) -> [PlayerPad] {
        guard let layouts, let emulator = PadEmulator.emulator(id: BackendID.libretro, consoleKey: game.consoleKey) else { return [] }
        return layouts.players(for: game, emulator: emulator, executable: executable).filter {
            // A gun in place of one of several controllers is another
            // controller than the one laid out.
            system.controllers.isEmpty || gun?.devices[$0.player - 1] == nil
        }
    }

    /// What each player chose to hold, by port.
    private static func devices(
        system: LibretroSystem, game: GameDefinition, controllers: ControllerChoosing?
    ) -> [Int: Int] {
        guard !system.controllers.isEmpty else { return [:] }
        return (1...LibretroSystem.choosingPlayers).reduce(into: [:]) { devices, player in
            let key = controllers?.controllerKey(of: player, in: game) ?? game.consoleKey
            devices[player - 1] = system.controllers[key]
        }
    }

    /// Asking also starts (or restarts) the download of a missing core.
    func launchProblem(for game: GameDefinition) -> String? {
        guard let system = LibretroSystem.system(forConsoleKey: game.consoleKey) else {
            return String(localized: "The built-in player cannot run \(game.consoleTitle) games.")
        }
        guard !system.needsFirmware(for: game.mediaURL) || firmware.isReady(system) else {
            return String(localized: "\(game.consoleTitle) games need the console's BIOS file. To add yours, open Preferences > Platforms, select \(game.consoleTitle) and follow the steps in its Emulator tab.")
        }
        let core = LibretroRunChoice.core(for: game) ?? system.core
        // After a failed update, for one without a connection, the old build plays.
        guard cores.installedCore(core) == nil || (cores.isOutdated(core) && cores.failure(of: core) == nil) else { return nil }
        guard core.source != nil else {
            return String(localized: "OmniEmu does not include a core for \(game.consoleTitle) games. Pick another emulator in Preferences > Platforms, or see there where to put a core you built yourself.")
        }
        let failure = cores.failure(of: core)
        cores.install(core)
        if let failure {
            return String(localized: "The \(core.displayName) core could not be downloaded (\(failure)). Trying again now.")
        }
        return String(localized: "Downloading the \(core.displayName) core for \(game.consoleTitle) games. Try again in a moment.")
    }

    /// Only arcade machines have a coin slot.
    func acceptsCoins(for game: GameDefinition) -> Bool {
        LibretroSystem.system(forConsoleKey: game.consoleKey)?.isArcade == true
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
        launch(game, lightGuns: lightGuns, credits: 0)
    }

    func canStream(_ game: GameDefinition) -> Bool {
        LibretroSystem.system(forConsoleKey: game.consoleKey) != nil
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, onTV address: String) -> Bool {
        guard canStream(game) else { return false }
        tray.tvAddress = address
        defer { tray.tvAddress = nil }
        return launch(game, lightGuns: lightGuns, credits: 0)
    }

    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, credits: Int) -> Bool {
        guard launchProblem(for: game) == nil else { return false }
        tray.coins = acceptsCoins(for: game) ? credits : 0
        do {
            try preparations[game.consoleKey]?.prepare(gun: Self.gun(for: game, lightGuns: lightGuns))
        } catch {
            NSLog("OmniEmu player: cannot write the core's settings: %@", error.localizedDescription)
        }
        return launcher.launch(game, lightGuns: lightGuns)
    }

    func terminate() { launcher.terminate() }
}

extension EmulatorBackend {
    static let libretro = EmulatorBackend(
        id: BackendID.libretro,
        displayName: LibretroProvider.builtInName,
        makeProvider: { config, deps in
            let folders = LibretroPlayerFolders(paths: deps.paths)
            let host = deps.host
            let mediaScanner = deps.mediaScanner(for: BackendID.libretro)
            let cores = deps.libretroCores ?? LibretroCoreStoreImpl(
                folders: folders, files: host.files, downloader: host.network, extractor: host.zips,
                builds: PinnedCoreBuildsImpl(), timing: CoreReplacementTimingImpl()
            )
            let storage = ConsoleStorage(paths: deps.paths)
            return LibretroProvider(
                config: config,
                folders: folders,
                cores: cores,
                firmware: ConsoleFirmwareStoreImpl(
                    player: LibretroFirmwareStoreImpl(directory: folders.system, files: host.files),
                    support: ConsoleSupportStoreImpl(storage: storage, files: host.files)
                ),
                fs: host.files,
                mediaScanner: mediaScanner,
                systems: deps.consoleKeys.map(LibretroSystem.systems) ?? LibretroSystem.all,
                pickedConsoles: deps.pickedConsoles,
                storage: storage,
                identifier: LibretroGameIdentifierImpl(
                    zipReader: host.gameFiles.zips, discReader: host.gameFiles.nintendoDiscs, files: host.files
                ),
                scanners: [
                    DOSGameScannerImpl.console.key: DOSGameScannerImpl.standard(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner, deps: deps
                    ),
                    RPCS3Provider.console.key: PS3GameScannerImpl(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner,
                        discFiles: host.gameFiles.discs, fs: host.files
                    ),
                    PS4GameScannerImpl.console.key: PS4GameScannerImpl(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner, fs: host.files
                    ),
                    CemuProvider.console.key: WiiUGameScannerImpl(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner, fs: host.files
                    ),
                    MacXenosProvider.console.key: Xbox360GameScannerImpl(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner,
                        discs: host.gameFiles.xboxDiscs, packages: host.gameFiles.xboxPackages, fs: host.files
                    ),
                    MAMELauncher.arcadeConsoleKey: ArcadeGameScannerImpl(
                        label: LibretroProvider.builtInName, mediaScanner: mediaScanner,
                        sources: [
                            arcadeSets(core: folders.file(of: .mame), player: config.executable, deps: deps),
                            StoredArcadeSetsImpl(cacheDirectory: deps.paths.cacheDirectory, files: host.files),
                        ]
                    ),
                ],
                gunLayouts: deps.padLayouts,
                controllers: deps.padLayouts,
                padLayouts: deps.padLayouts,
                gameFacts: deps.gameFacts,
                preparations: [
                    RPCS3Provider.console.key: PS3MoveSettingsImpl(
                        directory: folders.system.appendingPathComponent("rpcs3"), fileSystem: host.files
                    ),
                ],
                resuming: deps.resuming,
                processLauncher: deps.host.makePlayerLauncher(),
                inheritedEnvironment: deps.host.environment,
                language: deps.host.language,
                coinPrice: deps.coinPrice
            )
        }, consoles: LibretroSystem.all.map(\.console),
        precedence: .builtIn,
        platformsFromStart: Set(LibretroSystem.standard.map(\.console.key)),
        bundledExecutable: "Contents/Helpers/OmniEmuPlayer.app/Contents/MacOS/OmniEmuPlayer",
        consoleImports: Dictionary(
            uniqueKeysWithValues: LibretroSystem.all.map { ($0.console.key, LibretroProvider.imports(for: $0)) }
        ),
        // The player tells the platform from the file type, and for disc
        // images from the name of the folder they are in.
        ownFolders: .kept,
        // Disc images look alike; the platform's folder settles it.
        folderGroups: FolderGroups(group: { $0 }, consoleKey: { ConsoleCatalog.isKnown($0) ? $0 : nil }),
        gameFacts: { _, host in
            ["neogeo": NeoGeoGameFactsImpl(
                table: host.bundle.url(forResource: "neogeo-sets", withExtension: "tsv"), files: host.files
            )]
        },
        setConsoleKeys: Set(LibretroSystem.all.filter(\.isArcade).map(\.console.key))
    )

    /// What the core tells is kept where an installed MAME's answers are, by
    /// version, so two of the same version are asked once.
    @MainActor
    private static func arcadeSets(
        core: URL, player: String, deps: EmulatorProviderFactory.Dependencies
    ) -> CoreArcadeSetsImpl {
        let runner = CoreMAMERunnerImpl(player: player, runner: deps.host.processes)
        let version = MAMEVersionResolver(runner: runner)
        return CoreArcadeSetsImpl(
            core: core, files: deps.host.files,
            metadata: MAMEMetadataStore(
                executable: core.path, paths: deps.paths, fs: deps.host.files, runner: runner, versionResolver: version
            ),
            catver: MAMECatverStore(
                executable: core.path, paths: deps.paths, fs: deps.host.files,
                allowDownload: deps.allowCategoryDownload, http: deps.host.network, versionResolver: version
            )
        )
    }
}
