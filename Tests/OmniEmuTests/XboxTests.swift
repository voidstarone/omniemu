import CryptoKit
import XCTest
@testable import OmniEmu

/// Made-up discs and packages with only what tells them apart.
enum XboxFixtures {
    static func disc(program: String, partition: Int = 0) -> Data {
        var data = Data(count: partition + 35 * 2048)
        func put(_ bytes: [UInt8], at offset: Int) {
            data.replaceSubrange(partition + offset ..< partition + offset + bytes.count, with: bytes)
        }
        put(Array("MICROSOFT*XBOX*MEDIA".utf8) + [34, 0, 0, 0, 0, 8, 0, 0], at: 0x10000)
        put([UInt8](repeating: 0, count: 13) + [UInt8(program.utf8.count)] + Array(program.utf8), at: 34 * 2048)
        return data
    }

    static func package(_ signature: String = "LIVE", kind: UInt32, name: String = "", title: String = "") -> Data {
        var data = Data(count: 0x2000)
        func put(_ bytes: [UInt8], at offset: Int) { data.replaceSubrange(offset ..< offset + bytes.count, with: bytes) }
        func wide(_ text: String) -> [UInt8] { text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } }
        put(Array(signature.utf8), at: 0)
        put((0 ..< 4).map { UInt8(kind >> (24 - 8 * $0) & 0xFF) }, at: 0x344)
        put(wide(name), at: 0x411)
        put(wide(title), at: 0x1691)
        return data
    }
}

final class XboxGameReaderTests: XCTestCase {
    private let fs = FakeFS()
    private let url = URL(fileURLWithPath: "/d/game", isDirectory: false)
    private var reader: XboxGameReaderImpl { XboxGameReaderImpl(files: fs) }

    private func generation(_ data: Data) throws -> XboxGeneration? {
        try fs.writeData(data, to: url, options: [])
        return reader.generation(ofDisc: url)
    }

    private func package(_ data: Data) throws -> XboxPackage? {
        try fs.writeData(data, to: url, options: [])
        return reader.package(at: url)
    }

    func testTheProgramTellsTheConsole() throws {
        XCTAssertEqual(try generation(XboxFixtures.disc(program: "default.xbe")), .xbox)
        XCTAssertEqual(try generation(XboxFixtures.disc(program: "Default.xex")), .xbox360)
        XCTAssertEqual(try generation(XboxFixtures.disc(program: "default.xex", partition: 0x208_0000)), .xbox360, "behind the film")
        XCTAssertNil(try generation(XboxFixtures.disc(program: "other.xex")))
    }

    func testDamagedAndOtherFilesAreNeither() throws {
        XCTAssertNil(try generation(Data()))
        XCTAssertNil(try generation(Data(count: 0x20000)))
        XCTAssertNil(try generation(XboxFixtures.disc(program: "default.xbe").prefix(0x10010)))
        XCTAssertNil(try generation(XboxFixtures.disc(program: "default.xbe").prefix(34 * 2048)))
        XCTAssertNil(reader.generation(ofDisc: URL(fileURLWithPath: "/nowhere.iso")))
        XCTAssertNil(try package(Data("LIVE".utf8)))
        XCTAssertNil(try package(Data(count: 0x2000)))
    }

    func testPackagesTellGamesFromTheRest() throws {
        XCTAssertEqual(try package(XboxFixtures.package(kind: 0xD0000, name: "Braid")), XboxPackage(isGame: true, title: "Braid"))
        XCTAssertEqual(try package(XboxFixtures.package("CON ", kind: 0x7000, title: "Fable™")), XboxPackage(isGame: true, title: "Fable™"))
        XCTAssertEqual(try package(XboxFixtures.package("PIRS", kind: 0x2, name: "Map Pack")), XboxPackage(isGame: false, title: "Map Pack"))
        XCTAssertEqual(try package(XboxFixtures.package(kind: 0x1)), XboxPackage(isGame: false, title: nil))
    }
}

@MainActor
final class MacXenosProviderTests: XCTestCase {
    private let fs = FakeFS()

    private func provider(process: ProcessLaunching = IdleProcess()) -> MacXenosProvider {
        let reader = XboxGameReaderImpl(files: fs)
        return MacXenosProvider(
            config: EmulatorConfig(
                id: BackendID.macXenos, displayName: "macXenos", executable: "/fake/macXenos",
                mediaDirectories: [MediaDirectoryConfig(path: "/x360")], extraArgs: ["--fullscreen=true"]
            ),
            fs: fs,
            scanner: Xbox360GameScannerImpl(
                label: "test", mediaScanner: MediaScannerImpl(fs: fs), discs: reader, packages: reader, fs: fs
            ),
            processLauncher: process, inheritedEnvironment: [:]
        )
    }

    private func write(_ path: String, _ data: Data = Data("x".utf8)) throws {
        try fs.writeData(data, to: URL(fileURLWithPath: path), options: [])
    }

    func testListsEveryKindOfGameAndNothingElse() async throws {
        for folder in ["/x360", "/x360/Halo 3", "/x360/Braid", "/x360/God", "/x360/God/4D53.data"] { fs.addDir(folder) }
        try write("/x360/Fable II (USA).iso", XboxFixtures.disc(program: "default.xex"))
        try write("/x360/Jet Set Radio Future.iso", XboxFixtures.disc(program: "default.xbe"))
        try write("/x360/Unread.iso")
        try write("/x360/Gears.zar")
        try write("/x360/Halo 3/default.xex")
        try write("/x360/Halo 3/maps", XboxFixtures.package(kind: 0xD0000, name: "Inside a game"))
        try write("/x360/Braid/5841", XboxFixtures.package(kind: 0xD0000, name: "Braid"))
        try write("/x360/Braid/5842", XboxFixtures.package(kind: 0x2, name: "Add-on"))
        try write("/x360/God/4D53", XboxFixtures.package(kind: 0x7000, name: "Crackdown"))
        try write("/x360/God/4D53.data/Data0000", XboxFixtures.package(kind: 0x7000, name: "A piece"))
        try write("/x360/README")

        let provider = provider()
        let games = await withCheckedContinuation { continuation in provider.loadGames { continuation.resume(returning: $0) } }

        XCTAssertEqual(games.map(\.title).sorted(), ["Braid", "Crackdown", "Fable II", "Gears", "Halo 3", "Unread"])
        XCTAssertEqual(Set(games.map(\.systemKey)), ["macxenos:xbox360"])
        XCTAssertEqual(Set(games.map(\.consoleTitle)), ["Xbox 360"])
    }

    func testAFolderStartsByItsProgram() throws {
        final class Recorder: ProcessLaunching {
            let isRunning = false
            let launchedPID: Int32? = nil
            private(set) var arguments: [String] = []
            func launch(
                executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
                onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
            ) -> Bool {
                self.arguments = arguments
                return true
            }
            func terminate() {}
        }
        fs.addDir("/x360/Halo 3")
        try write("/x360/Halo 3/default.xex")
        let process = Recorder(), launcher = provider(process: process).launcher
        launcher.launch(.fixture(mediaPath: "/x360/Halo 3"), lightGuns: false)
        XCTAssertEqual(process.arguments, ["--fullscreen=true", "/x360/Halo 3/default.xex"])
        launcher.launch(.fixture(mediaPath: "/x360/Fable.iso"), lightGuns: false)
        XCTAssertEqual(process.arguments, ["--fullscreen=true", "/x360/Fable.iso"])
    }

    func testIsFoundWithItsGameFolders() {
        fs.addFile("/Applications/macXenos.app/Contents/MacOS/macXenos")
        fs.write(
            "/fake/home/Library/Application Support/macXenos/game_folders.toml", "folders = [ '/games/360', \"/more \\\"x\\\"\" ]"
        )
        let detected = EmulatorDetector.detect(
            fs: fs, home: URL(fileURLWithPath: "/fake/home", isDirectory: true), application: ConfigSurroundings.fixture.application
        )
        XCTAssertEqual(detected.map(\.id), [BackendID.macXenos])
        XCTAssertEqual(detected.first?.mediaDirectories.map(\.path), ["/games/360", "/more \"x\""])
        XCTAssertEqual(detected.first?.extraArgs, ["--fullscreen=true"])
    }

    func testDamagedFolderListsGiveWhatCanBeRead() {
        XCTAssertEqual(MacXenosFolderParser.directoryPaths(""), [])
        XCTAssertEqual(MacXenosFolderParser.directoryPaths("folders = []"), [])
        XCTAssertEqual(MacXenosFolderParser.directoryPaths("folders = [\n    '/a',\n    '/b"), ["/a"])
        XCTAssertEqual(MacXenosFolderParser.directoryPaths("other_folders = ['/a']"), [])
    }
}

/// What dropping a game or a BIOS file does.
final class XboxImportTests: XCTestCase {
    private let fs = FakeFS(strict: true)

    private func write(_ path: String, _ data: Data) throws -> URL {
        let url = URL(fileURLWithPath: path, isDirectory: false)
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(data, to: url, options: [])
        return url
    }

    func testDetectsDiscsAndPackages() throws {
        let reader = XboxGameReaderImpl(files: fs)
        let detector = XboxDetectorImpl(discs: reader, packages: reader)
        XCTAssertEqual(detector.detect(try write("/d/a.iso", XboxFixtures.disc(program: "default.xbe"))), .certain("xbox"))
        XCTAssertEqual(detector.detect(try write("/d/b.ISO", XboxFixtures.disc(program: "default.xex"))), .certain("xbox360"))
        XCTAssertEqual(detector.detect(try write("/d/5841", XboxFixtures.package(kind: 0xD0000))), .certain("xbox360"))
        XCTAssertNil(detector.detect(try write("/d/5842", XboxFixtures.package(kind: 0x2))), "an add-on")
        XCTAssertNil(detector.detect(try write("/d/c.iso", Data(count: 4096))))
        XCTAssertNil(detector.detect(try write("/d/Makefile", Data("all:".utf8))))
    }

    func testFilesWithoutATypeAreNotTakenForXboxGames() throws {
        let identifier = LibretroGameIdentifierImpl(zipReader: UnreadableGameFiles(), discReader: UnreadableGameFiles(), files: fs)
        let file = try write("/d/Makefile", Data("all:".utf8))
        XCTAssertNil(FileTypeDetectorImpl(identifier: identifier, files: fs).detect(file))
        XCTAssertEqual(
            FileTypeDetectorImpl(identifier: identifier, files: fs).detect(try write("/d/a.zar", Data("x".utf8))), .certain("xbox360")
        )
    }

    func testAPackageKeepsItsContents() throws {
        let package = try write("/d/4D53", Data("LIVE".utf8))
        _ = try write("/d/4D53.data/Data0000", Data("1".utf8))
        _ = try write("/d/other.data/x", Data("2".utf8))
        XCTAssertEqual(try GameFileSet(game: package, on: fs).files.map(\.path).sorted(), ["4D53", "4D53.data/Data0000"])
        let disc = try write("/d/other.iso", Data("3".utf8))
        XCTAssertEqual(try GameFileSet(game: disc, on: fs).files.map(\.path), ["other.iso"])
    }

    func testDiscsGoByTheFolder() {
        let identifier = LibretroGameIdentifierImpl(zipReader: UnreadableGameFiles(), discReader: UnreadableGameFiles(), files: fs)
        func console(_ path: String) -> String? {
            identifier.system(of: URL(fileURLWithPath: path), group: nil, among: LibretroSystem.all)?.console.key
        }
        XCTAssertEqual(console("/roms/Xbox/a.iso"), "xbox")
        XCTAssertEqual(console("/roms/Microsoft Xbox/A/a.iso"), "xbox")
        XCTAssertEqual(console("/roms/x/a.xiso"), "xbox")
        XCTAssertEqual(console("/roms/Xbox 360/a.iso"), "xbox360")
    }

    // MARK: - BIOS

    /// With stand-ins: the real files are not ours to keep here.
    private func system(boot: Data, bios: Data) throws -> LibretroSystem {
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "xbox"))
        func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        system.firmware = zip(system.firmware, [boot, bios]).map {
            LibretroFirmware(fileName: $0.fileName, md5: md5($1), size: $1.count, part: $0.part)
        }
        return system
    }

    func testNeedsBothFiles() throws {
        let boot = Data(repeating: 1, count: 512), bios = Data(repeating: 2, count: 1 << 20)
        let system = try system(boot: boot, bios: bios)
        let store = LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/system", isDirectory: true), files: fs)
        XCTAssertFalse(store.isReady(system))

        XCTAssertTrue(store.add([try write("/mine/any name.rom", boot)], for: system), "right, though not enough")
        XCTAssertFalse(store.isReady(system))
        XCTAssertFalse(store.isReady(system, for: .usa))
        let need = BIOSNeed(system: system, region: .usa, installed: store.installed(for: system))
        XCTAssertEqual(need.examples, ["Complex_4627v1.03.bin"], "only what is missing")
        XCTAssertFalse(store.add([try write("/mine/other.bin", Data(count: 1 << 20))], for: system))

        XCTAssertTrue(store.add([try write("/mine/flash.bin", bios)], for: system))
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try fs.readData(from: URL(fileURLWithPath: "/system/xemu/mcpx_1.0.bin")), boot)
        XCTAssertEqual(try fs.readData(from: URL(fileURLWithPath: "/system/xemu/Complex_4627v1.03.bin")), bios)
    }

    func testEitherVersionOfTheBIOSIsEnough() throws {
        let system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "xbox"))
        let boot = try XCTUnwrap(system.firmware.first { $0.part == "boot" })
        let versions = system.firmware.filter { $0.part == "bios" }
        XCTAssertEqual(versions.count, 2)
        XCTAssertEqual(Set(versions.map(\.fileName)), ["xemu/Complex_4627v1.03.bin"], "the name the core looks for")
        for version in versions {
            XCTAssertFalse(system.isComplete(with: [version]), "the boot ROM is needed too")
            XCTAssertTrue(system.isComplete(with: [boot, version]))
        }
        XCTAssertFalse(system.isComplete(with: versions))
        XCTAssertEqual(BIOSNeed(system: system, region: nil, installed: [boot]).examples, ["Complex_4627v1.03.bin"], "named once")
    }

    func testOneVersionOfASinglePartIsEnough() throws {
        let playStation = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "psx"))
        XCTAssertFalse(playStation.isComplete(with: []))
        XCTAssertTrue(playStation.isComplete(with: [playStation.firmware[0]]))
        XCTAssertFalse(playStation.isComplete(with: [playStation.firmware[0]], for: .usa), "another region's")
        XCTAssertTrue(try XCTUnwrap(LibretroSystem.system(forConsoleKey: "nes")).isComplete(with: []))
    }

    @MainActor
    func testTheGuideTellsWhichFileIsMissing() {
        func step(_ installed: Set<String>) -> PlatformPlayerGuide.Step {
            let files = ["boot.bin", "bios.bin"].map { PlatformBIOS.File(name: $0, region: nil, isInstalled: installed.contains($0)) }
            let bios = PlatformBIOS(
                files: files, acceptsAnyVersion: false, size: 512, isReady: installed.count == 2, isSearching: false, note: nil
            )
            let core = PlatformCore(name: "xemu", credit: LibretroCoreID.xemu.credit, state: .installed)
            return PlatformPlayerGuide(platform: "Xbox", core: core, bios: bios, isInUse: true).steps[1]
        }
        XCTAssertFalse(step([]).text.contains("Still missing"))
        XCTAssertTrue(step(["boot.bin"]).text.contains("Installed: boot.bin. Still missing: bios.bin."))
        XCTAssertFalse(step(["boot.bin"]).isDone)
        XCTAssertTrue(step(["boot.bin", "bios.bin"]).isDone)
    }
}
