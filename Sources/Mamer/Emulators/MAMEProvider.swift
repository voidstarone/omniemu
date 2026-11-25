import Foundation

/// MAME backend: scans rom directories (arcade sets and software lists),
/// merges with `-listxml` / `-listsoftware` metadata, launches via the
/// MAME binary.
@MainActor
final class MAMEProvider: EmulatorProvider {
    let id = "mame"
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
        gameMappings: MAMEGameMappingStore = MAMEGameMappingStore()
    ) {
        self.displayName = config.displayName
        self.executable = config.executable
        self.mediaDirectories = config.mediaDirectories
        self.metadata = MAMEMetadataStore(executable: config.executable, paths: paths, fs: fs)
        self.catver = catver ?? MAMECatverStore(executable: config.executable, paths: paths, fs: fs, allowDownload: allowCategoryDownload)
        // Arcade rom directories, passed to MAME via -rompath so games found
        // on any scanned volume launch even if mame.ini points elsewhere.
        let romPath = config.mediaDirectories
            .filter { $0.group == nil }
            .map { (($0.path as NSString).expandingTildeInPath) }
        // Recoil feedback reads MAME's output network server; enable it when
        // the recoil system is on. Respect a user-supplied -output value.
        var extraArgs = config.extraArgs
        if recoilOutput, !extraArgs.contains("-output") {
            extraArgs += ["-output", "network"]
        }
        // Assets the configured args rely on are ensured before every
        // spawn: the fallback bezel artwork, and the layered ctrlr file
        // (system-wide assignments plus per-game overrides) that mapped
        // launches pass via -ctrlr.
        let mameDirectory = URL(fileURLWithPath: config.executable).deletingLastPathComponent()
        let needsFallbackArtwork = extraArgs.contains("-fallback_artwork")
        let mappingSystem = mameMappings ?? MAMEMappingConfig()
        let prepareAssets = {
            if needsFallbackArtwork {
                FallbackBezelGenerator.ensure(mameDirectory: mameDirectory)
            }
            MAMECtrlrConfig.ensure(in: mameDirectory, system: mappingSystem, games: gameMappings.snapshot())
        }
        self.launcher = MAMELauncher(
            executable: config.executable,
            extraArgs: extraArgs,
            lightgunExtraArgs: config.lightgunExtraArgs,
            romPath: romPath,
            prepareForLaunch: prepareAssets,
            ctrlrApplicable: { game in
                MAMEMappingResolver.applies(to: game, override: gameMappings.mapping(for: game.shortName))
            },
            gunCalibration: gunCalibration
        )
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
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
        var games: [GameDefinition] = []

        for media in scanned {
            // "hotd(1).zip" is a browser re-download of "hotd"; look the real
            // set name up so the entry shows proper metadata.
            let stripped = GameDefinition.duplicateStripped(media.name)
            if let machine = media.directory.group, let list = software[machine] {
                let machineHasLightgun = machines[machine]?.lightgun ?? false
                let console = ConsoleCatalog.console(forMAMESoftwareList: machine)
                if let meta = list[media.name] ?? stripped.flatMap({ list[$0] }) {
                    games.append(GameDefinition(
                        shortName: meta.name,
                        title: meta.description,
                        year: meta.year,
                        publisher: meta.publisher,
                        systemKey: "mame:\(machine)",
                        systemTitle: console?.title ?? GameDefinition.prettySystem(machine),
                        emulatorID: id,
                        mediaURL: media.url,
                        consoleKey: console?.key ?? machine,
                        consoleTitle: console?.title ?? GameDefinition.prettySystem(machine),
                        isLightGun: machineHasLightgun,
                        cloneOf: meta.cloneOf,
                        cloneOfTitle: meta.cloneOf.flatMap { list[$0]?.description }
                    ))
                } else {
                    games.append(.orphan(emulatorID: id, mediaURL: media.url, systemTitle: GameDefinition.prettySystem(machine), displayName: stripped))
                }
            } else if let meta = machines[media.name] ?? stripped.flatMap({ machines[$0] }) {
                let systemKey: String
                let systemTitle: String
                if meta.isBios {
                    systemKey = "mame:bios"
                    systemTitle = "BIOSes"
                } else {
                    systemKey = "mame:\(Self.sourceKey(meta))"
                    systemTitle = Self.sourceTitle(meta)
                }
                games.append(GameDefinition(
                    shortName: meta.name,
                    title: meta.description,
                    year: meta.year,
                    publisher: meta.manufacturer,
                    systemKey: systemKey,
                    systemTitle: systemTitle,
                    emulatorID: id,
                    mediaURL: media.url,
                    consoleKey: "arcade",
                    consoleTitle: "Arcade",
                    isLightGun: meta.lightgun,
                    isBios: meta.isBios,
                    cloneOf: meta.cloneOf,
                    cloneOfTitle: meta.cloneOf.flatMap { machines[$0]?.description },
                    genre: categories[meta.name] ?? meta.category,
                    controls: meta.controls,
                    buttons: meta.buttons
                ))
            } else {
                games.append(.orphan(emulatorID: id, mediaURL: media.url, displayName: stripped))
            }
        }

        return games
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
