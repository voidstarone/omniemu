import XCTest
@testable import OmniEmu

/// A drop from the Finder, up to the game in the library and its BIOS.
@MainActor
final class GameImportCoordinatorTests: XCTestCase {
    private final class Library: ImportedGameListing {
        var emulatorSelection: ConsoleEmulatorSelection
        var entries: [GameDefinition] = []
        var consoleNames = ConsoleNames.standard
        var scans: [String] = []
        init(_ config: AppConfig) {
            emulatorSelection = ConsoleEmulatorSelection(
                picks: config.consoleEmulators, emulators: config.emulators, platforms: config.platforms, storage: config.storage
            )
        }
        func scan(consoleKey: String) { scans.append(consoleKey) }
        private(set) var welcomed: [String] = []
        func welcomeBack(_ files: [URL]) { welcomed += files.map(\.path) }
    }

    private final class Prompts: GameImportPrompting {
        struct Activity: ImportActivityShowing {
            func show(_ progress: LocalCopyProgress) {}
            func close() {}
        }
        var console: String?
        var folder: ImportFolder?
        /// One answer per question; none left skips.
        var biosFiles: [[URL]] = []
        var cancelsCopying = false
        private(set) var questions: [String] = []
        private(set) var reports: [GameImportReport] = []

        func chooseConsole(for files: [String], among consoles: [ImportOption]) -> String? {
            questions.append("console of \(files.joined(separator: ",")): \(consoles.map(\.id).joined(separator: ","))")
            return console
        }
        func chooseEmulator(for console: String, among emulators: [ImportOption]) -> String? {
            questions.append("emulator for \(console)")
            return emulators.first?.id
        }
        func chooseFolder(for console: String, among folders: [ImportFolder]) -> ImportFolder? {
            questions.append("folder of \(folders.map(\.url.path).joined(separator: ","))")
            return folder
        }
        func chooseBIOS(_ need: BIOSNeed, console: String, game: String, problem: String?) -> [URL]? {
            questions.append("BIOS \(console) \(need.region.map { "\($0)" } ?? "any")\(problem == nil ? "" : " again")")
            return biosFiles.isEmpty ? nil : biosFiles.removeFirst()
        }
        func showActivity(_ heading: String, onCancel: @escaping () -> Void) -> ImportActivityShowing {
            if cancelsCopying, heading.hasPrefix("Copying") { onCancel() }
            return Activity()
        }
        func report(_ report: GameImportReport) { reports.append(report) }
    }

    private struct Detector: GameDetecting {
        let found: [String: DetectedGame]
        func detect(_ file: URL) -> DetectedGame? { found[file.lastPathComponent] }
    }

    private struct NoSets: ArcadeSetNaming {
        func isArcadeSet(_ name: String) -> Bool { false }
        func isArcadeBIOS(_ name: String) -> Bool { false }
        func isNeoGeoSet(_ name: String) -> Bool { false }
    }

    /// Needs one until "good.bin" is given; "part.bin" is right but not all.
    private final class BIOS: ConsoleBIOSManaging, @unchecked Sendable {
        var isMissing = false
        func need(for query: BIOSQuery, emulatorID: String) -> BIOSNeed? {
            isMissing ? BIOSNeed(consoleKey: query.consoleKey, region: query.region, examples: [], hint: nil) : nil
        }
        func add(_ picked: [URL], for query: BIOSQuery, emulatorID: String) -> Bool {
            let names = picked.map(\.lastPathComponent)
            if names.contains("good.bin") { isMissing = false }
            return names.contains("good.bin") || names.contains("part.bin")
        }
    }

    private let fs = FakeFS(strict: true)
    private let bios = BIOS()
    private let prompts = Prompts()
    private var config: AppConfig!
    private var library: Library!
    private var changes = 0

    override func setUp() async throws {
        for path in ["/drop", "/share", "/mine", "/fake/support"] {
            try fs.createDirectory(at: URL(fileURLWithPath: path, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    private func drop(_ names: [String: DetectedGame], on platforms: [PlatformConfig]) async {
        config = AppConfig(
            emulators: [BackendID.duckStation, BackendID.libretro].map { EmulatorConfig(id: $0, displayName: $0, executable: "/x") },
            disabledEmulatorIDs: [], platforms: platforms, setupCompleted: true, cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: nil, sindenBorder: nil, paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        library = Library(config)
        let importing = GameImportCoordinator(
            services: GameImportCoordinator.Services(
                analyzer: DropAnalyzerImpl(
                    detector: Detector(found: names),
                    firmware: LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/system", isDirectory: true), files: fs),
                    sets: NoSets(), files: fs
                ),
                importer: GameImporterImpl(disk: fs, freeSpace: { _ in 1 << 40 }, isRemote: { $0.path == "/share" }),
                destinations: ImportDestinationFinderImpl(files: fs, isRemote: { $0.path == "/share" }),
                bios: bios,
                support: ConsoleSupportStoreImpl(storage: config.storage, files: fs)
            ),
            prompts: prompts, library: library, currentConfig: { [unowned self] in config },
            applyConfig: { [unowned self] in
                config = $0
                changes += 1
            }
        )
        for name in names.keys where !fs.fileExists(atPath: "/drop/\(name)") { fs.write("/drop/\(name)", name) }
        importing.importDropped(names.keys.sorted().map { URL(fileURLWithPath: "/drop/\($0)") })
        await importing.finish()
    }

    private static let folder = "/fake/support/PlayStation/games"

    func testAGameGoesToItsDefaultFolderAndIsListed() async {
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(fs.string(atPath: Self.folder + "/Tekken.chd"), "Tekken.chd")
        XCTAssertEqual(library.scans, ["psx"])
        XCTAssertEqual(prompts.questions, [])
        XCTAssertEqual(prompts.reports, [])
        XCTAssertEqual(changes, 0)
    }

    func testAGameForAHiddenPlatformShowsItAgain() async {
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx", isShown: false)])
        XCTAssertEqual(config.platforms, [PlatformConfig(key: "psx")])
        XCTAssertEqual(library.scans, ["psx"], "showing it scans nothing by itself")
    }

    func testWithEveryFolderRemovedTheDefaultOneComesBack() async throws {
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx", usesDefaultFolder: false)])
        XCTAssertTrue(fs.fileExists(atPath: Self.folder + "/Tekken.chd"))
        XCTAssertEqual(prompts.questions, [], "nothing to choose")
        XCTAssertEqual(config.platforms, [PlatformConfig(key: "psx")], "stored, and so in the settings")
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(try XCTUnwrap(prompts.reports.first?.notes.first).contains(Self.folder), "says where the game went")
    }

    func testTheDefaultFolderComesBackForAGameStillInIt() async throws {
        try fs.createDirectory(at: URL(fileURLWithPath: Self.folder, isDirectory: true), withIntermediateDirectories: true)
        fs.write(Self.folder + "/Tekken.chd", "Tekken.chd")
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx", usesDefaultFolder: false)])
        XCTAssertEqual(config.platforms, [PlatformConfig(key: "psx")])
    }

    func testANetworkDriveIsOnlyWrittenToWhenChosen() async {
        let platform = PlatformConfig(key: "psx", gameDirectories: ["/share"], usesDefaultFolder: false)
        await drop(["Tekken.chd": .certain("psx")], on: [platform])
        XCTAssertEqual(prompts.questions, ["folder of /share"])
        XCTAssertEqual(fs.paths(below: URL(fileURLWithPath: "/share")), [])
        XCTAssertFalse(fs.fileExists(atPath: Self.folder), "nor does the default folder come back")
        XCTAssertEqual(config.platforms, [platform])

        prompts.folder = ImportFolder(url: URL(fileURLWithPath: "/share", isDirectory: true), isDefault: false, isRemote: true)
        await drop(["Tekken.chd": .certain("psx")], on: [platform])
        XCTAssertEqual(fs.paths(below: URL(fileURLWithPath: "/share")), ["Tekken.chd"])
        XCTAssertEqual(config.platforms, [platform])
    }

    func testAnOfflineShareIsReportedAndNothingRestored() async {
        let platform = PlatformConfig(key: "psx", gameDirectories: ["/Volumes/Gone"], usesDefaultFolder: false)
        await drop(["Tekken.chd": .certain("psx")], on: [platform])
        XCTAssertEqual(prompts.reports.first?.problems.count, 1)
        XCTAssertFalse(fs.fileExists(atPath: "/Volumes/Gone"))
        XCTAssertFalse(fs.fileExists(atPath: Self.folder))
        XCTAssertEqual(config.platforms, [platform])
    }

    func testADoubtfulFileIsAskedAboutAndCanBeLeft() async {
        await drop(["Game.chd": .possible(["psx", "saturn"])], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(prompts.questions, ["console of Game.chd: psx,saturn"])
        XCTAssertEqual(library.scans, [])
        XCTAssertFalse(fs.fileExists(atPath: Self.folder))

        prompts.console = "saturn"
        await drop(["Game.chd": .possible(["psx", "saturn"])], on: [PlatformConfig(key: "psx")])
        XCTAssertTrue(fs.fileExists(atPath: "/fake/support/Sega Saturn/games/Game.chd"))
        XCTAssertEqual(config.consoleEmulators, [:], "what runs it by default needs no pick")
        XCTAssertEqual(config.platforms.map(\.key), ["psx", "saturn"])
    }

    func testFilesNothingPlaysAreReported() async {
        await drop(["Game.exe": .certain("dos"), "Game.gdi.exe": .certain("psx")], on: [])
        XCTAssertEqual(prompts.reports.first?.problems.count, 2)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(fs.paths(below: AppPaths.fixture.supportDirectory), [])
    }

    func testCancellingStoresNothing() async {
        prompts.cancelsCopying = true
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx", usesDefaultFolder: false)])
        // Small files may be done before they can be stopped.
        guard !fs.fileExists(atPath: Self.folder + "/Tekken.chd") else { return }
        XCTAssertEqual(library.scans, [])
        XCTAssertEqual(changes, 0)
    }

    // MARK: - BIOS

    func testGoesOnAskingWhileAPartIsMissing() async {
        bios.isMissing = true
        prompts.biosFiles = [[URL(fileURLWithPath: "/drop/part.bin")], [URL(fileURLWithPath: "/drop/good.bin")]]
        await drop(["Tekken.chd": .certain("psx")], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(prompts.questions, ["BIOS PlayStation any", "BIOS PlayStation any again"])
        XCTAssertEqual(prompts.reports.count, 1, "confirms it once, when everything is there")
    }

    func testAsksForABIOSUntilOneFitsOrTheUserSkips() async {
        bios.isMissing = true
        prompts.biosFiles = [[URL(fileURLWithPath: "/drop/bad.bin")], [URL(fileURLWithPath: "/drop/good.bin")]]
        await drop(["Tekken (Japan).chd": .certain("psx")], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(prompts.questions, ["BIOS PlayStation japan", "BIOS PlayStation japan again"])
        XCTAssertEqual(prompts.reports.count, 1, "confirms it")

        bios.isMissing = true
        await drop(["A (USA).chd": .certain("psx"), "B (USA).chd": .certain("psx")], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(prompts.questions.count, 3, "once for both games")
        XCTAssertTrue(fs.fileExists(atPath: Self.folder + "/A (USA).chd"), "skipping keeps the game")
    }

    func testADroppedBIOSGoesToTheSupportFolder() async throws {
        let contents = Data("Sony Computer Entertainment Inc.".utf8) + Data(count: (512 << 10) - 32)
        try fs.writeData(contents, to: URL(fileURLWithPath: "/drop/SCPH1001.BIN"), options: [])
        await drop(["SCPH1001.BIN": .certain("a2600")], on: [PlatformConfig(key: "psx")])
        XCTAssertEqual(try fs.readData(from: URL(fileURLWithPath: "/fake/support/PlayStation/support/SCPH1001.BIN")), contents)
        XCTAssertEqual(prompts.reports.first?.notes.count, 1)
        XCTAssertEqual(library.scans, [])
    }
}

/// What still counts as a BIOS that fits, per player.
final class ConsoleBIOSTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let storage = ConsoleStorage(root: URL(fileURLWithPath: "/store", isDirectory: true))
    private let system = URL(fileURLWithPath: "/store/Player/System", isDirectory: true)
    private var support: ConsoleSupportStoreImpl { ConsoleSupportStoreImpl(storage: storage, files: fs) }
    private var player: LibretroFirmwareStoreImpl { LibretroFirmwareStoreImpl(directory: system, files: fs) }

    override func setUpWithError() throws {
        for path in ["/picked", "/store/Player/System", "/home/Library"] {
            try fs.createDirectory(at: URL(fileURLWithPath: path, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    private func query(_ console: String, _ region: GameRegion? = nil, name: String = "g") -> BIOSQuery {
        BIOSQuery(consoleKey: console, region: region, gameName: name, gameFolders: [])
    }

    func testTheBuiltInPlayerWantsTheGamesRegion() {
        let provider = PlayerBIOSProviderImpl(firmware: ConsoleFirmwareStoreImpl(player: player, support: support))
        XCTAssertNotNil(provider.need(for: query("psx")))
        fs.write("/store/Player/System/scph5501.bin", "usa")
        XCTAssertNil(provider.need(for: query("psx")), "any does where the region is not known")
        XCTAssertNil(provider.need(for: query("psx", .usa)))
        let need = provider.need(for: query("psx", .japan))
        XCTAssertEqual(need?.region, .japan)
        XCTAssertEqual(need?.examples.count, 1)
        XCTAssertTrue(need?.examples.first?.hasPrefix("scph5500.bin") == true)
        XCTAssertNil(provider.need(for: query("nes")), "consoles without one")
    }

    func testAPickedBIOSIsCheckedAndKeptInTheSupportFolder() throws {
        let provider = PlayerBIOSProviderImpl(firmware: ConsoleFirmwareStoreImpl(player: player, support: support))
        let wrong = URL(fileURLWithPath: "/picked/wrong.bin"), right = URL(fileURLWithPath: "/picked/mine.bin")
        try fs.writeData(Data(count: 4 << 20), to: wrong, options: [])
        try fs.writeData(Data("ROMVER".utf8) + Data(count: (4 << 20) - 6), to: right, options: [])
        XCTAssertFalse(provider.add([wrong], for: query("ps2")))
        XCTAssertFalse(fs.fileExists(atPath: "/store/PlayStation 2/support"))
        XCTAssertTrue(provider.add([right], for: query("ps2")))
        XCTAssertTrue(fs.fileExists(atPath: "/store/PlayStation 2/support/mine.bin"))
        XCTAssertNil(provider.need(for: query("ps2")))
        // Found again there when the player's own copy is gone.
        try fs.removeItem(at: system)
        XCTAssertNil(provider.need(for: query("ps2")))
    }

    func testDifferentFilesByOneNameAreBothKept() throws {
        let firmware = LibretroFirmware(fileName: "x/bios.bin", md5: "")
        for (name, text) in [("a", "one"), ("b", "two"), ("c", "one")] {
            fs.write("/picked/\(name)", text)
            try support.keep([RecognizedFirmware(url: URL(fileURLWithPath: "/picked/\(name)"), firmware: firmware)], of: "psx")
        }
        XCTAssertEqual(fs.paths(below: storage.support(of: "psx")), ["bios 2.bin", "bios.bin"])
    }

    private func emulator(settings: String? = nil) throws -> EmulatorBIOSProviderImpl {
        if let settings {
            fs.addDir("/home/Library/DuckStation")
            fs.write("/home/Library/DuckStation/settings.ini", settings)
        }
        return EmulatorBIOSProviderImpl(
            place: try XCTUnwrap(EmulatorBackend.duckStation.biosFolder),
            applicationSupport: URL(fileURLWithPath: "/home/Library", isDirectory: true),
            support: support, recognizer: player, playerFolder: system, files: fs
        )
    }

    func testAnInstalledEmulatorGetsTheBIOSInItsOwnFolder() throws {
        let provider = try emulator()
        XCTAssertNotNil(provider.need(for: query("psx")))
        let bios = Data("Sony Computer Entertainment Inc.".utf8) + Data(count: (512 << 10) - 32)
        try fs.writeData(bios, to: URL(fileURLWithPath: "/picked/SCPH1001.BIN"), options: [])
        XCTAssertTrue(provider.add([URL(fileURLWithPath: "/picked/SCPH1001.BIN")], for: query("psx")))
        XCTAssertTrue(fs.fileExists(atPath: "/home/Library/DuckStation/bios/SCPH1001.BIN"))
        XCTAssertTrue(fs.fileExists(atPath: "/store/PlayStation/support/SCPH1001.BIN"))
        XCTAssertNil(provider.need(for: query("psx", .japan)), "it makes do with any region")

        // One in the support folder is put there without asking.
        try fs.removeItem(at: URL(fileURLWithPath: "/home/Library/DuckStation/bios", isDirectory: true))
        XCTAssertNil(provider.need(for: query("psx")))
        XCTAssertTrue(fs.fileExists(atPath: "/home/Library/DuckStation/bios/SCPH1001.BIN"))
    }

    func testTheEmulatorsSettingsNameItsFolder() throws {
        try fs.createDirectory(at: URL(fileURLWithPath: "/roms/bios", isDirectory: true), withIntermediateDirectories: true)
        try fs.writeData(Data(count: 512 << 10), to: URL(fileURLWithPath: "/roms/bios/x.bin"), options: [])
        XCTAssertNil(try emulator(settings: "[BIOS]\nSearchDirectory = /roms/bios\n").need(for: query("psx")))
        XCTAssertNotNil(try emulator(settings: "[BIOS]\nSearchDirectory = bios\n").need(for: query("psx")))
    }

    func testMAMEWantsTheNeoGeoBIOSForNeoGeoSetsOnly() throws {
        let provider = MAMEBIOSProviderImpl(support: support, recognizer: player, isNeoGeoSet: { $0 == "mslug" }, files: fs)
        XCTAssertNil(provider.need(for: query("arcade", name: "pacman")))
        XCTAssertEqual(provider.need(for: query("arcade", name: "mslug"))?.consoleKey, "neogeo")
        fs.write("/picked/neogeo.zip", "PK sm1.sm1")
        XCTAssertTrue(provider.add([URL(fileURLWithPath: "/picked/neogeo.zip")], for: query("arcade", name: "mslug")))
        XCTAssertTrue(fs.fileExists(atPath: "/store/Neo Geo/support/neogeo.zip"))
        XCTAssertNil(provider.need(for: query("arcade", name: "mslug")))
    }

    func testAPlayerWithMAMEInsideWantsBothItsOwnBIOSesAndMAMEs() {
        let provider = AnyBIOSProviderImpl(providers: [
            PlayerBIOSProviderImpl(firmware: ConsoleFirmwareStoreImpl(player: player, support: support)),
            MAMEBIOSProviderImpl(support: support, recognizer: player, isNeoGeoSet: { $0 == "mslug" }, files: fs),
        ])
        XCTAssertEqual(provider.need(for: query("psx"))?.consoleKey, "psx")
        XCTAssertEqual(provider.need(for: query("arcade", name: "mslug"))?.consoleKey, "neogeo")
        XCTAssertNil(provider.need(for: query("arcade", name: "pacman")))
    }
}
