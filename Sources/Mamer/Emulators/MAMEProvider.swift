import Foundation

/// MAME backend: scans rom directories (arcade sets and software lists),
/// merges with `-listxml` / `-listsoftware` metadata, launches via the
/// MAME binary.
@MainActor
final class MAMEProvider: EmulatorProvider {
    let id = BackendID.mame
    let displayName: String
    let launcher: GameLauncher

    private let executable: String
    private let mediaDirectories: [MediaDirectoryConfig]
    private let metadata: MAMEMetadataStore
    private let catver: MAMECatverStore
    private let mediaScanner: MediaScanning

    init(
        config: EmulatorConfig,
        recoilOutput: Bool,
        paths: AppPaths = .defaultPaths(),
        fs: FileSystem = DefaultFileSystem(),
        mediaScanner: MediaScanning? = nil,
        catver: MAMECatverStore? = nil,
        allowCategoryDownload: Bool = true,
        mameMappings: MAMEMappingConfig? = nil,
        gunCalibration: [Int: GunCalibrationConfig]? = nil,
        reaperBindings: ReaperBindingConfig? = nil,
        globalPorts: MAMEPortOverrides = MAMEPortOverrides(),
        gameMappings: MAMEGameMappingStore = MAMEGameMappingStore(),
        resuming: GameResuming? = nil,
        suspendScripting: MAMESuspendScripting? = nil,
        padLayouts: PadLaunchLayouts? = nil
    ) {
        self.displayName = config.displayName
        self.executable = config.executable
        self.mediaDirectories = config.mediaDirectories
        self.metadata = MAMEMetadataStore(executable: config.executable, paths: paths, fs: fs)
        self.catver = catver ?? MAMECatverStore(executable: config.executable, paths: paths, fs: fs, allowDownload: allowCategoryDownload)
        let plan = MAMELaunchPlan.assemble(
            config: config,
            recoilOutput: recoilOutput,
            mameMappings: mameMappings,
            gameMappings: gameMappings,
            gunCalibration: gunCalibration,
            reaperBindings: reaperBindings,
            globalPorts: globalPorts,
            padLayouts: padLayouts,
            fs: fs
        )
        self.launcher = MAMELauncher(
            executable: config.executable,
            extraArgs: plan.extraArgs,
            lightgunExtraArgs: config.lightgunExtraArgs,
            romPath: plan.romPath,
            prepareForLaunch: plan.prepareAssets,
            ctrlrApplicable: plan.ctrlrApplicable,
            padArguments: plan.padArguments,
            gunCalibration: plan.gunCalibration,
            resuming: resuming,
            suspendScripting: suspendScripting,
            fileSystem: fs
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
    }

    @MainActor
    private final class LaunchPads {
        var players: [PlayerPad] = []
        var arguments: [String] = []
    }

    /// Everything a MAME launch depends on, assembled from the config and
    /// the layered mapping system. Kept out of the provider so init stays a
    /// wiring step instead of mixing policy (what args mean) with assembly
    /// (what the provider holds).
    private struct MAMELaunchPlan {
        let romPath: [String]
        let extraArgs: [String]
        let prepareAssets: (GameDefinition) -> Void
        let ctrlrApplicable: (GameDefinition) -> Bool
        /// Read after `prepareAssets`.
        let padArguments: () -> [String]
        let gunCalibration: [Int: GunCalibrationConfig]?

        @MainActor
        static func assemble(
            config: EmulatorConfig,
            recoilOutput: Bool,
            mameMappings: MAMEMappingConfig?,
            gameMappings: MAMEGameMappingStore,
            gunCalibration: [Int: GunCalibrationConfig]?,
            reaperBindings: ReaperBindingConfig?,
            globalPorts: MAMEPortOverrides,
            padLayouts: PadLaunchLayouts?,
            fs: FileSystem
        ) -> MAMELaunchPlan {
            // Arcade rom directories, passed to MAME via -rompath so games
            // found on any scanned volume launch even if mame.ini points
            // elsewhere.
            let romPath = config.mediaDirectories
                .filter { $0.group == nil }
                .map { (($0.path as NSString).expandingTildeInPath) }
            // Recoil feedback reads MAME's output network server; enable it
            // when the recoil system is on. Respect a user-supplied
            // -output value.
            var extraArgs = config.extraArgs
            if recoilOutput, !extraArgs.contains("-output") {
                extraArgs += ["-output", "network"]
            }
            // Assets the configured args rely on are ensured before every
            // spawn: the fallback bezel artwork, and the layered ctrlr file
            // (global MAME controls plus per-game overrides) that mapped
            // launches pass via -ctrlr.
            let mameDirectory = URL(fileURLWithPath: config.executable).deletingLastPathComponent()
            let needsFallbackArtwork = extraArgs.contains("-fallback_artwork")
            let mappingSystem = mameMappings ?? MAMEMappingConfig()
            // The pads found while preparing a launch, for the arguments
            // built right after.
            let launchPads = LaunchPads()
            let prepareAssets = { (game: GameDefinition) in
                launchPads.players = padLayouts?.players(for: game, emulator: .mame, executable: config.executable) ?? []
                if needsFallbackArtwork {
                    FallbackBezelGenerator.ensure(mameDirectory: mameDirectory, fs: fs)
                }
                let pads = MAMEPadPorts(players: launchPads.players, gunSticks: mappingSystem.gunSticks)
                launchPads.arguments = pads.launchArguments
                MAMECtrlrConfig.ensure(
                    in: mameDirectory,
                    system: mappingSystem,
                    games: gameMappings.snapshot(),
                    reaperBindings: reaperBindings ?? ReaperBindingConfig(),
                    globalPorts: globalPorts,
                    pads: pads,
                    fileSystem: fs
                )
            }
            let ctrlrApplicable: (GameDefinition) -> Bool = { game in
                !launchPads.players.isEmpty || MAMEMappingResolver.applies(
                    to: game,
                    override: gameMappings.mapping(for: game.shortName),
                    globalPorts: globalPorts
                )
            }
            return MAMELaunchPlan(
                romPath: romPath,
                extraArgs: extraArgs,
                prepareAssets: prepareAssets,
                ctrlrApplicable: ctrlrApplicable,
                padArguments: { launchPads.arguments },
                gunCalibration: gunCalibration
            )
        }
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        metadata.loadMachines { [weak self] machines in
            guard let self else { return }
            let softwareMachines = Set(self.mediaDirectories.compactMap(\.group))
            self.metadata.loadSoftware(machines: softwareMachines) { [weak self] software in
                guard let self else { return }
                self.catver.loadCategories { [weak self] categories in
                    guard let self else { return }
                    completion(self.buildGames(machines: machines, software: software, categories: categories))
                }
            }
        }
    }

    private func buildGames(
        machines: [String: MachineMetadata],
        software: [String: [String: SoftwareMetadata]],
        categories: [String: String]
    ) -> [GameDefinition] {
        let scanned = mediaScanner.scan(
            directories: mediaDirectories,
            extensions: ["zip"],
            label: "MAME",
            directoryKind: "rom"
        )
        return scanned.compactMap { media in
            // "hotd(1).zip" is a browser re-download of "hotd"; look the real
            // set name up so the entry shows proper metadata.
            let stripped = GameDefinition.duplicateStripped(media.name)
            if let game = softwareGame(for: media, strippedName: stripped, machines: machines, software: software) {
                return game
            }
            let meta = machines[media.name] ?? stripped.flatMap { machines[$0] }
            guard Self.isPlayable(meta, machinesKnown: !machines.isEmpty) else { return nil }
            return machineGame(for: media, meta: meta, machines: machines, categories: categories)
                ?? .orphan(emulatorID: id, mediaURL: media.url, displayName: stripped)
        }
    }

    /// Whether an arcade rom zip is a game to list. BIOS sets and sets MAME
    /// will not run are support files, as are zips `-listxml` has no
    /// machine for: those are device roms (namco51, qsound_hle, ...),
    /// which MAME lists only as devices. Without a machine list at all
    /// (the dump failed) every zip lists, so nothing playable vanishes.
    nonisolated static func isPlayable(_ meta: MachineMetadata?, machinesKnown: Bool) -> Bool {
        guard let meta else { return !machinesKnown }
        return !meta.isBios && meta.runnable
    }

    /// Software-list entry: the media sits in a directory with a MAME
    /// software-list group ("megadriv", "snes"...) and metadata comes from
    /// `-listsoftware`.
    private func softwareGame(
        for media: ScannedMedia,
        strippedName: String?,
        machines: [String: MachineMetadata],
        software: [String: [String: SoftwareMetadata]]
    ) -> GameDefinition? {
        guard let machine = media.directory.group, let list = software[machine] else { return nil }
        let machineHasLightgun = machines[machine]?.lightgun ?? false
        let console = ConsoleCatalog.console(forMAMESoftwareList: machine)
        let fallbackTitle = GameDefinition.prettySystem(machine)
        if let meta = list[media.name] ?? strippedName.flatMap({ list[$0] }) {
            let title = console?.title ?? fallbackTitle
            return GameDefinition(
                shortName: meta.name,
                title: meta.description,
                year: meta.year,
                publisher: meta.publisher,
                systemKey: "\(id):\(machine)",
                systemTitle: title,
                emulatorID: id,
                mediaURL: media.url,
                consoleKey: console?.key ?? machine,
                consoleTitle: title,
                isLightGun: machineHasLightgun,
                cloneOf: meta.cloneOf,
                cloneOfTitle: meta.cloneOf.flatMap { list[$0]?.description }
            )
        }
        return .orphan(emulatorID: id, mediaURL: media.url, systemTitle: fallbackTitle, displayName: strippedName)
    }

    /// Arcade set: metadata comes from `-listxml` machines.
    private func machineGame(
        for media: ScannedMedia,
        meta: MachineMetadata?,
        machines: [String: MachineMetadata],
        categories: [String: String]
    ) -> GameDefinition? {
        guard let meta else { return nil }
        return GameDefinition(
            shortName: meta.name,
            title: meta.description,
            year: meta.year,
            publisher: meta.manufacturer,
            systemKey: "\(id):\(Self.sourceKey(meta))",
            systemTitle: Self.sourceTitle(meta),
            emulatorID: id,
            mediaURL: media.url,
            consoleKey: MAMELauncher.arcadeConsoleKey,
            consoleTitle: "Arcade",
            isLightGun: meta.lightgun,
            cloneOf: meta.cloneOf,
            cloneOfTitle: meta.cloneOf.flatMap { machines[$0]?.description },
            genre: categories[meta.name] ?? meta.category,
            controls: meta.controls,
            buttons: meta.buttons
        )
    }

    private static func sourceKey(_ meta: MachineMetadata) -> String {
        guard let source = meta.sourceFile else { return "unknown" }
        let base = (source as NSString).lastPathComponent
        return (base as NSString).deletingPathExtension
    }

    private static func sourceTitle(_ meta: MachineMetadata) -> String {
        GameDefinition.prettySystem(sourceKey(meta))
    }
}

extension EmulatorBackend {
    private static let arcade = ConsoleCatalog.console(forKey: MAMELauncher.arcadeConsoleKey)
    private static let discConsoleKeys: Set<String> = ["psx", "saturn", "segacd", "pcenginecd"]

    static let mame = EmulatorBackend(
        id: BackendID.mame,
        displayName: "MAME",
        makeProvider: { config, deps in
            MAMEProvider(
                config: config,
                recoilOutput: deps.recoilOutput,
                paths: deps.paths,
                mediaScanner: deps.mediaScanner(for: BackendID.mame),
                allowCategoryDownload: deps.allowCategoryDownload,
                mameMappings: deps.mameMappings,
                gunCalibration: deps.gunCalibration,
                reaperBindings: deps.reaperBindings,
                globalPorts: deps.mamePortOverrides,
                gameMappings: deps.gameMappings,
                resuming: deps.resuming,
                suspendScripting: deps.mameSuspendScripting,
                padLayouts: deps.padLayouts
            )
        }, consoles: [arcade],
        imports: MediaImportRule(extensions: ["zip"]),
        // Cartridge software lists; disc ones are not zips, which is all
        // the provider scans.
        optionalConsoles: ConsoleCatalog.all
            .filter { ConsoleCatalog.mameSoftwareList(forConsoleKey: $0.key) != nil && !discConsoleKeys.contains($0.key) }
            .map { OptionalConsole(console: $0, importExtensions: ["zip"]) },
        runsUncataloguedConsoles: true,
        folderGroups: FolderGroups(
            group: { $0 == arcade.key ? nil : ConsoleCatalog.mameSoftwareList(forConsoleKey: $0) ?? $0 },
            consoleKey: { ConsoleCatalog.console(forMAMESoftwareList: $0)?.key ?? $0 }
        )
    )
}
