import XCTest
@testable import mamer

@MainActor
private final class FakeCores: LibretroCoreStore {
    var installed: Set<String> = []
    var failures: [String: String] = [:]
    private(set) var requested: [String] = []

    func installedCore(_ core: LibretroCoreID) -> URL? {
        installed.contains(core.name) ? URL(fileURLWithPath: "/cores/\(core.fileName)") : nil
    }
    func install(_ core: LibretroCoreID) { requested.append(core.name) }
    func failure(of core: LibretroCoreID) -> String? { failures[core.name] }
}

private final class RecordingProcess: ProcessLaunching {
    let isRunning = false
    let launchedPID: Int32? = nil
    private(set) var arguments: [String]?

    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        self.arguments = arguments
        return true
    }

    func terminate() {}
}

private struct StubZips: ZipDirectoryReading {
    var members: [String: [ZipMember]] = [:]
    func members(ofArchive url: URL) -> [ZipMember]? { members[url.lastPathComponent] }
}

private func member(_ path: String..., size: UInt64) -> ZipMember {
    ZipMember(path: path, size: size, crc32: 0)
}

final class LibretroGameIdentifierTests: XCTestCase {
    private func console(_ name: String, size: UInt64? = nil, zip: [ZipMember]? = nil) -> String? {
        let identifier = LibretroGameIdentifierImpl(
            zipReader: StubZips(members: zip.map { [name: $0] } ?? [:]),
            fileSize: { _ in size }
        )
        return identifier.system(of: URL(fileURLWithPath: "/g/\(name)"))?.console.key
    }

    func testFileTypes() {
        XCTAssertEqual(console("a.nes"), "nes")
        XCTAssertEqual(console("a.SFC"), "snes")
        XCTAssertEqual(console("a.gen"), "genesis")
        XCTAssertEqual(console("a.gb"), "gb")
        XCTAssertEqual(console("a.gbc"), "gbc")
        XCTAssertNil(console("a.iso"))
    }

    func testMarkdownIsNotAMegaDriveGame() {
        XCTAssertEqual(console("Sonic.md", size: 524_288), "genesis")
        XCTAssertNil(console("README.md", size: 4096))
        XCTAssertNil(console("CHANGELOG.md", size: 70_001))
        XCTAssertNil(console("gone.md"))
    }

    func testZipsGoByTheirLargestGame() {
        XCTAssertEqual(
            console("a.zip", zip: [member("README.md", size: 900), member("sub", "Game (U).smc", size: 524_288)]),
            "snes"
        )
        XCTAssertNil(console("mame.zip", zip: [member("rom.u1", size: 65_536)]))
        XCTAssertNil(console("broken.zip"))
    }
}

@MainActor
final class LibretroProviderTests: XCTestCase {
    private let cores = FakeCores()
    private let process = RecordingProcess()
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/cache", isDirectory: true)
    )

    private func provider(files: [String] = [], zips: StubZips = StubZips()) -> LibretroProvider {
        let fs = FakeFS()
        files.forEach { fs.addFile("/games/\($0)") }
        return LibretroProvider(
            config: EmulatorConfig(
                id: BackendID.libretro,
                displayName: "Built-in Player",
                executable: "/fake/MamerPlayer",
                mediaDirectories: [MediaDirectoryConfig(path: "/games")]
            ),
            paths: paths,
            cores: cores,
            fs: fs,
            identifier: LibretroGameIdentifierImpl(zipReader: zips, fileSize: { _ in nil }),
            processLauncher: process
        )
    }

    private var nesGame: GameDefinition {
        .fixture(emulatorID: BackendID.libretro, mediaPath: "/games/Tetris.zip", consoleKey: "nes")
    }

    func testListsGamesPerConsoleAndFetchesOnlyTheirCores() async {
        let provider = provider(
            files: ["Tetris (USA).nes", "Tetris (USA).zip", "Tetris (USA).gb", "Zelda DX (U) [C][!].gbc", "pacman.zip"],
            zips: StubZips(members: [
                "Tetris (USA).zip": [member("Tetris (USA).nes", size: 49_168)],
                "pacman.zip": [member("pacman.6e", size: 4096)],
            ])
        )
        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }

        XCTAssertEqual(games.map(\.shortName), ["gb/Tetris (USA)", "nes/Tetris (USA)", "gbc/Zelda DX (U) [C][!]"])
        XCTAssertEqual(games.map(\.title), ["Tetris", "Tetris", "Zelda DX"])
        XCTAssertEqual(games.map(\.systemKey), ["libretro:gb", "libretro:nes", "libretro:gbc"])
        XCTAssertEqual(cores.requested.sorted(), ["gambatte", "nestopia"])
    }

    func testLaunchPassesCoreGameAndPerConsoleSaves() {
        cores.installed = ["nestopia"]
        XCTAssertTrue(provider().launcher.launch(nesGame, lightGuns: false))
        XCTAssertEqual(process.arguments, [
            "--core", "/cores/nestopia_libretro.dylib",
            "--game", "/games/Tetris.zip",
            "--saves", "/support/Player/Saves/nes",
            "--system", "/support/Player/System",
        ])
    }

    func testMissingCoreBlocksTheLaunchAndIsFetched() throws {
        let launcher = try XCTUnwrap(provider().launcher as? LaunchReadinessChecking)
        XCTAssertEqual(
            launcher.launchProblem(for: nesGame),
            "Downloading the Nestopia core for NES games. Try again in a moment."
        )
        XCTAssertEqual(cores.requested, ["nestopia"])
        XCTAssertFalse(launcher.launch(nesGame, lightGuns: false))
        XCTAssertNil(process.arguments)

        cores.failures = ["nestopia": "offline"]
        XCTAssertEqual(
            launcher.launchProblem(for: nesGame),
            "The Nestopia core could not be downloaded (offline). Trying again now."
        )
    }

    func testBuiltInPlayerIsDetectedWhereverMamerIs() {
        let fs = FakeFS()
        let player = "/Apps/Mamer.app/Contents/Helpers/MamerPlayer.app/Contents/MacOS/MamerPlayer"
        fs.addFile(player)
        fs.executablePaths.insert(player)
        let detected = EmulatorDetector.detect(
            fs: fs,
            home: URL(fileURLWithPath: "/fake/home"),
            builtInPlayer: URL(fileURLWithPath: player)
        )
        XCTAssertEqual(detected.map(\.id), [BackendID.libretro])
        XCTAssertEqual(detected.first?.executable, player)
        // This test runs inside Mamer, so the bundle must hold the player.
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: EmulatorDetector.builtInPlayer.path))
    }
}

@MainActor
final class LibretroCoreStoreTests: XCTestCase {
    private struct Downloader: FileDownloading {
        let response: HTTPResponse
        func download(_ url: URL, to destination: URL) async -> HTTPResponse { response }
    }

    private struct Extractor: ZipExtracting {
        func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(member)
            try Data("core".utf8).write(to: file)
            return file
        }
    }

    private let core = LibretroCoreID(name: "nestopia", displayName: "Nestopia")
    private var directory = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testInstallsACore() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, downloader: Downloader(response: .ok(Data())), extractor: Extractor())
        XCTAssertNil(store.installedCore(core))
        store.install(core)
        try await waitUntil { store.installedCore(core) != nil }
        XCTAssertEqual(store.installedCore(core)?.lastPathComponent, "nestopia_libretro.dylib")
        XCTAssertNil(store.failure(of: core))
    }

    func testFailedDownloadIsReported() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, downloader: Downloader(response: .status(503)), extractor: Extractor())
        store.install(core)
        try await waitUntil { store.failure(of: core) != nil }
        XCTAssertNil(store.installedCore(core))
        XCTAssertTrue(store.failure(of: core)?.contains("503") ?? false)
    }
}
