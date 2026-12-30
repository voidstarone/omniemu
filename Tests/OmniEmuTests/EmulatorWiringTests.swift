import XCTest
@testable import OmniEmu

// MARK: - Fakes

@MainActor
private final class RecordingProcessLauncher: ProcessLaunching {
    var isRunning = false
    var launchedPID: Int32? = 1
    var lastEnvironment: [String: String]?

    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        lastEnvironment = environment
        isRunning = true
        return true
    }

    func terminate() {
        isRunning = false
    }
}

private final class RecordingConfigurator: EmulatorGunConfigurator {
    private(set) var launches: [(shortName: String, lightGuns: Bool)] = []

    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool) {
        launches.append((game.shortName, lightGuns))
    }
}

private final class StubScanner: MediaScanning {
    private let media: [ScannedMedia]

    init(paths: [String]) {
        media = paths.map {
            ScannedMedia(directory: MediaDirectoryConfig(path: "/roms"), url: URL(fileURLWithPath: $0, isDirectory: false))
        }
    }

    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        subfolders: SubfolderScan
    ) -> [ScannedMedia] {
        media
    }

    func scanFolders(directories: [MediaDirectoryConfig], label: String, subfolders: SubfolderScan, isGame: (URL) -> Bool) -> [ScannedMedia] {
        []
    }
}

private final class StubDiscReader: DiscMetadataReading {
    func serial(in url: URL) -> String? { nil }
    func pbpTitle(in url: URL) -> String? { nil }
}

// MARK: - ProcessGameLauncher environment decorators

@MainActor
final class ProcessGameLauncherEnvironmentTests: XCTestCase {
    private static let inherited = ["PATH": "/usr/bin:/bin"]

    private func launchEnvironment(
        buildEnvironment: ((GameDefinition, Bool) -> [String: String])? = nil,
        decorators: [ProcessGameLauncher.EnvironmentDecorator]? = nil
    ) -> [String: String]? {
        let process = RecordingProcessLauncher()
        let launcher: ProcessGameLauncher
        if let decorators {
            launcher = ProcessGameLauncher(
                executable: "/fake/emu",
                label: "Fake",
                buildArguments: { _, _ in [] },
                buildEnvironment: buildEnvironment,
                processLauncher: process,
                inheritedEnvironment: Self.inherited,
                environmentDecorators: decorators
            )
        } else {
            launcher = ProcessGameLauncher(
                executable: "/fake/emu",
                label: "Fake",
                buildArguments: { _, _ in [] },
                buildEnvironment: buildEnvironment,
                processLauncher: process,
                inheritedEnvironment: Self.inherited
            )
        }
        launcher.launch(.fixture(shortName: "g"), lightGuns: false)
        return process.lastEnvironment
    }

    func testDefaultKeepsTodaysGunGamepadEnvironment() {
        let environment = launchEnvironment(buildEnvironment: { _, _ in ["KEEP": "1"] })
        XCTAssertEqual(environment?["KEEP"], "1")
        XCTAssertEqual(environment?["SDL_GAMECONTROLLERCONFIG"], GunGamepadMapping.controllerConfig)
        XCTAssertEqual(environment?[ProcessGameLauncher.hidapiXbox360Hint], "0")
    }

    func testDefaultInheritsProcessEnvironmentWhenBackendSuppliesNone() {
        let environment = launchEnvironment()
        XCTAssertEqual(environment?["PATH"], "/usr/bin:/bin")
        XCTAssertNotNil(environment?["SDL_GAMECONTROLLERCONFIG"])
    }

    func testEmptyDecoratorListLeavesTheBackendEnvironmentUntouched() {
        let environment = launchEnvironment(buildEnvironment: { _, _ in ["ONLY": "this"] }, decorators: [])
        XCTAssertEqual(environment, ["ONLY": "this"])
    }

    func testDecoratorsRunInOrderOverTheBackendEnvironment() {
        let first: ProcessGameLauncher.EnvironmentDecorator = { environment in
            var environment = environment
            environment["STEP"] = "first"
            return environment
        }
        let second: ProcessGameLauncher.EnvironmentDecorator = { environment in
            var environment = environment
            environment["SEEN"] = environment["STEP"]
            environment["STEP"] = "second"
            return environment
        }
        let environment = launchEnvironment(buildEnvironment: { _, _ in [:] }, decorators: [first, second])
        XCTAssertEqual(environment?["SEEN"], "first")
        XCTAssertEqual(environment?["STEP"], "second")
        XCTAssertNil(environment?["SDL_GAMECONTROLLERCONFIG"], "a custom list replaces the default decorator")
    }
}

// MARK: - Provider wiring

@MainActor
final class ProviderWiringTests: XCTestCase {
    private func loadGames(from provider: EmulatorProvider) async -> [GameDefinition] {
        await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
    }

    func testDuckStationLaunchGoesThroughTheInjectedConfigurator() {
        let recorder = RecordingConfigurator()
        let provider = DuckStationProvider(
            config: EmulatorConfig(id: BackendID.duckStation, displayName: "DuckStation", executable: "/nonexistent/duckstation-qt"),
            fs: FakeFS(),
            mediaScanner: StubScanner(paths: []),
            metadataReader: StubDiscReader(),
            gameDB: DuckStationGameDB(candidates: [], files: FakeFS()),
            gunConfigurator: recorder,
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        // The executable does not exist, so the spawn fails; the
        // configurator still runs first.
        provider.launcher.launch(.fixture(shortName: "pointblank", serial: "SLUS-00481"), lightGuns: true)

        XCTAssertEqual(recorder.launches.count, 1)
        XCTAssertEqual(recorder.launches.first?.shortName, "pointblank")
        XCTAssertEqual(recorder.launches.first?.lightGuns, true)
    }

    func testConsoleProvidersDeriveSystemKeyAndTitleFromTheirConsole() async {
        let fs = StrictMemoryFS()
        let duck = DuckStationProvider(
            config: EmulatorConfig(id: BackendID.duckStation, displayName: "DuckStation", executable: "/fake/duckstation"),
            fs: fs,
            mediaScanner: StubScanner(paths: ["/roms/Point Blank (USA).iso"]),
            metadataReader: StubDiscReader(),
            gameDB: DuckStationGameDB(candidates: [], files: FakeFS()),
            gunConfigurator: RecordingConfigurator(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )
        let pcsx2 = PCSX2Provider(
            config: EmulatorConfig(id: BackendID.pcsx2, displayName: "PCSX2", executable: "/fake/PCSX2.app/Contents/MacOS/PCSX2"),
            fs: fs,
            mediaScanner: StubScanner(paths: ["/roms/Time Crisis 2 (USA).iso"]),
            metadataReader: StubDiscReader(),
            gameIndex: GameIndexStore(candidates: [], fs: fs),
            gunConfigWriter: PCSX2GunConfigWriter(iniURL: URL(fileURLWithPath: "/fake/inis/PCSX2.ini"), fileSystem: fs),
            controllerDBWriter: PCSX2ControllerDBWriter(
                databaseURL: URL(fileURLWithPath: "/fake/db.txt"),
                bundledDatabaseURL: URL(fileURLWithPath: "/fake/bundled.txt"),
                fileSystem: fs
            ),
            padConfigWriter: PCSX2PadConfigWriter(root: URL(fileURLWithPath: "/fake"), fileSystem: fs),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )
        let rpcs3 = RPCS3Provider(
            config: EmulatorConfig(id: BackendID.rpcs3, displayName: "RPCS3", executable: "/fake/rpcs3"),
            scanner: PS3GameScannerImpl(
                label: "RPCS3", mediaScanner: StubScanner(paths: ["/roms/Some Game.iso"]),
                discFiles: UnreadableGameFiles(), fs: fs
            ),
            dataDirectory: nil,
            gunConfigWriter: nil,
            padProfiles: nil,
            wheelWriter: nil,
            packageInstaller: NoPackageInstaller(),
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        let cases: [(provider: EmulatorProvider, console: ConsoleCatalog.Console, key: String, title: String)] = [
            (duck, DuckStationProvider.console, "duckstation:psx", "PlayStation"),
            (pcsx2, PCSX2Provider.console, "pcsx2:ps2", "PlayStation 2"),
            (rpcs3, RPCS3Provider.console, "rpcs3:ps3", "PlayStation 3"),
        ]
        for item in cases {
            let games = await loadGames(from: item.provider)
            let game = try? XCTUnwrap(games.first)
            XCTAssertEqual(game?.systemKey, item.key)
            XCTAssertEqual(game?.systemTitle, item.title)
            XCTAssertEqual(game?.systemKey, "\(item.provider.id):\(item.console.key)")
            XCTAssertEqual(game?.systemTitle, item.console.title)
            XCTAssertEqual(game?.consoleKey, item.console.key)
        }
    }

    func testMAMEProviderEnsuresItsAssetsThroughTheInjectedFileSystem() {
        let fs = FakeFS()
        let paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: "/fake/support", isDirectory: true),
            cacheDirectory: URL(fileURLWithPath: "/fake/cache", isDirectory: true)
        )
        let runner = ScriptedProcessRunner.failingToLaunch()
        let versionResolver = MAMEVersionResolver(runner: runner)
        let provider = MAMEProvider(
            config: EmulatorConfig(id: BackendID.mame, displayName: "MAME", executable: "/fake/mame/mame"),
            recoilOutput: false,
            fs: fs,
            mediaScanner: StubScanner(paths: []),
            metadata: MAMEMetadataStore(
                executable: "/fake/mame/mame", paths: paths, fs: fs, runner: runner, versionResolver: versionResolver
            ),
            catver: MAMECatverStore(
                executable: "/fake/mame/mame", paths: paths, fs: fs, allowDownload: false, http: OfflineNetwork(),
                versionResolver: versionResolver
            ),
            gameMappings: MAMEGameMappingStore(
                paths: paths,
                fileURL: URL(fileURLWithPath: "/fake/support/mappings.json"),
                fs: fs
            ),
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        // The MAME binary does not exist, so the spawn fails; the assets
        // are ensured before it.
        provider.launcher.launch(.fixture(shortName: "hotd"), lightGuns: false)

        let ctrlr = fs.string(atPath: "/fake/mame/ctrlr/\(MAMECtrlrConfig.ctrlrName).cfg")
        XCTAssertNotNil(ctrlr, "the ctrlr file must land in the injected filesystem")
    }
}

// MARK: - Backend ids and catalogs

final class BackendIDTests: XCTestCase {
    func testPersistedSpellingsNeverChange() {
        XCTAssertEqual(BackendID.mame, "mame")
        XCTAssertEqual(BackendID.pcsx2, "pcsx2")
        XCTAssertEqual(BackendID.duckStation, "duckstation")
        XCTAssertEqual(BackendID.rpcs3, "rpcs3")
        XCTAssertEqual(BackendID.retroArch, "retroarch")
        XCTAssertEqual(BackendID.dosboxStaging, "dosbox-staging")
        XCTAssertEqual(BackendID.dolphin, "dolphin")
        XCTAssertEqual(BackendID.macXenos, "macxenos")
        XCTAssertEqual(BackendID.cemu, "cemu")
        XCTAssertEqual(BackendID.libretro, "libretro")
    }

    func testKnownBackendsAreExactlyTheBackendIDs() {
        XCTAssertEqual(
            EmulatorProviderFactory.knownBackends.map(\.id),
            [BackendID.mame, BackendID.pcsx2, BackendID.duckStation, BackendID.rpcs3, BackendID.retroArch, BackendID.dosboxStaging, BackendID.dolphin, BackendID.macXenos, BackendID.cemu, BackendID.libretro]
        )
    }

    @MainActor
    func testFactoryBuildsEachBackendUnderItsOwnID() {
        for backend in EmulatorProviderFactory.knownBackends {
            let config = EmulatorConfig(id: backend.id, displayName: backend.displayName, executable: "/nonexistent/emu")
            let deps = EmulatorProviderFactory.Dependencies(
                host: .fake(),
                paths: AppPaths(
                    supportDirectory: URL(fileURLWithPath: "/nonexistent/support", isDirectory: true),
                    cacheDirectory: URL(fileURLWithPath: "/nonexistent/cache", isDirectory: true)
                ),
                allowCategoryDownload: false,
                gameMappings: MAMEGameMappingStore(
                    paths: AppPaths(
                        supportDirectory: URL(fileURLWithPath: "/nonexistent/support", isDirectory: true),
                        cacheDirectory: URL(fileURLWithPath: "/nonexistent/cache", isDirectory: true)
                    ),
                    fileURL: URL(fileURLWithPath: "/nonexistent/support/mappings.json"),
                    fs: FakeFS()
                )
            )
            XCTAssertEqual(EmulatorProviderFactory.make(config: config, dependencies: deps)?.id, backend.id)
        }
    }
}

// MARK: - Detection under an injected home

final class EmulatorDetectorHomeTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/fake/home", isDirectory: true)

    private func addExecutable(_ path: String, to fs: FakeFS) {
        fs.addFile(path)
        fs.executablePaths.insert(path)
    }

    func testDetectsInstallsAndMinesConfigsUnderTheInjectedHome() {
        let fs = FakeFS()
        // DuckStation: per-user app bundle plus its settings.
        addExecutable("/fake/home/Applications/DuckStation.app/Contents/MacOS/DuckStation", to: fs)
        fs.write(
            "/fake/home/Library/Application Support/DuckStation/settings.ini",
            "[GameList]\nPaths = /games/psx\n"
        )
        // PCSX2: bare developer-directory build plus its ini.
        addExecutable("/fake/home/Developer/pcsx2/pcsx2-qt", to: fs)
        fs.write(
            "/fake/home/Library/Application Support/PCSX2/inis/PCSX2.ini",
            "[RecentIso]\nFilename0=/games/ps2/a.iso\n"
        )
        // RetroArch: per-user bundle; its playlist folder is derived from the home.
        addExecutable("/fake/home/Applications/RetroArch.app/Contents/MacOS/RetroArch", to: fs)
        // DOSBox Staging: system-wide bundle; no config lists game folders.
        addExecutable("/Applications/DOSBox Staging.app/Contents/MacOS/dosbox", to: fs)

        let detected = EmulatorDetector.detect(fs: fs, home: home, application: ConfigSurroundings.fixture.application)

        XCTAssertEqual(detected.map(\.id), [BackendID.pcsx2, BackendID.duckStation, BackendID.retroArch, BackendID.dosboxStaging])
        let byID = Dictionary(uniqueKeysWithValues: detected.map { ($0.id, $0) })
        XCTAssertEqual(byID[BackendID.pcsx2]?.executable, "/fake/home/Developer/pcsx2/pcsx2-qt")
        XCTAssertEqual(byID[BackendID.pcsx2]?.mediaDirectories.map(\.path), ["/games/ps2"])
        XCTAssertEqual(byID[BackendID.duckStation]?.executable, "/fake/home/Applications/DuckStation.app/Contents/MacOS/DuckStation")
        XCTAssertEqual(byID[BackendID.duckStation]?.mediaDirectories.map(\.path), ["/games/psx"])
        XCTAssertEqual(
            byID[BackendID.retroArch]?.mediaDirectories.map(\.path),
            ["/fake/home/Library/Application Support/RetroArch/playlists"]
        )
        XCTAssertEqual(byID[BackendID.dosboxStaging]?.executable, "/Applications/DOSBox Staging.app/Contents/MacOS/dosbox")
        XCTAssertEqual(byID[BackendID.dosboxStaging]?.mediaDirectories, [])
        XCTAssertEqual(byID[BackendID.dosboxStaging]?.extraArgs, ["--fullscreen"])
    }

    func testBundleInApplicationsBeatsDeveloperDirectory() {
        let fs = FakeFS()
        addExecutable("/Applications/PCSX2.app/Contents/MacOS/PCSX2", to: fs)
        addExecutable("/fake/home/Developer/pcsx2/pcsx2-qt", to: fs)

        let detected = EmulatorDetector.detect(fs: fs, home: home, application: ConfigSurroundings.fixture.application)

        XCTAssertEqual(detected.first?.executable, "/Applications/PCSX2.app/Contents/MacOS/PCSX2")
    }

    func testNothingInstalledUnderTheFakeHomeDetectsNothing() {
        XCTAssertEqual(EmulatorDetector.detect(fs: FakeFS(), home: home, application: ConfigSurroundings.fixture.application).count, 0)
        XCTAssertNil(EmulatorDetector.config(for: .mame, fs: FakeFS(), home: home))
    }

    func testDetectorsFitTheConfigSeamsOnceTheHomeIsKnown() {
        // AppConfig takes these as `(FileSystem) -> ...` values.
        let detect: (FileSystem) -> [EmulatorConfig] = { [home] in
            EmulatorDetector.detect(fs: $0, home: home, application: ConfigSurroundings.fixture.application)
        }
        let mame: (FileSystem) -> EmulatorConfig? = { [home] in EmulatorDetector.config(for: .mame, fs: $0, home: home) }
        XCTAssertEqual(detect(FakeFS()).count, 0)
        XCTAssertNil(mame(FakeFS()))
    }

    func testMAMEIsFoundInThePerUserApplicationsFolder() {
        let fs = FakeFS()
        addExecutable("/fake/home/Applications/mame0270.app/Contents/MacOS/mame", to: fs)

        let mame = EmulatorDetector.config(for: .mame, fs: fs, home: home)

        XCTAssertEqual(mame?.id, BackendID.mame)
        XCTAssertEqual(mame?.executable, "/fake/home/Applications/mame0270.app/Contents/MacOS/mame")
        XCTAssertEqual(mame?.mediaDirectories.map(\.path), ["/fake/home/Applications/mame0270.app/Contents/MacOS/roms"])
    }

    func testDefaultLocationsFollowTheInjectedHome() {
        XCTAssertEqual(
            PCSX2GunConfigWriter.defaultIniURL(home: home).path,
            "/fake/home/Library/Application Support/PCSX2/inis/PCSX2.ini"
        )
        XCTAssertEqual(
            PCSX2ControllerDBWriter.defaultDatabaseURL(home: home).path,
            "/fake/home/Library/Application Support/PCSX2/game_controller_db.txt"
        )
        XCTAssertEqual(
            DuckStationGunConfigWriter.defaultSettingsDirectory(home: home).path,
            "/fake/home/Library/Application Support/DuckStation/gamesettings"
        )
        XCTAssertEqual(
            RetroArchDatabaseStore.standardDirectories(executable: "/a/b/RetroArch", home: home).last?.path,
            "/fake/home/Library/Application Support/RetroArch"
        )
    }
}
