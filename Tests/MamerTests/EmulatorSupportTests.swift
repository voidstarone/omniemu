import XCTest
@testable import mamer

final class EmulatorSupportTests: XCTestCase {
    // MARK: - LightGunCatalog

    func testLightGunKeywordsPerSystem() {
        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "ps2", title: "Time Crisis 3 (USA)"))
        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "ps2", title: "Vampire Night"))
        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "ps2", title: "Gran Turismo 4"))

        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "psx", title: "Point Blank 2"))
        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "psx", title: "Elemental Gearbolt"))
        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "psx", title: "Final Fantasy VII"))

        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "ps3", title: "Deadstorm Pirates"))
        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "ps3", title: "Uncharted 2"))

        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "arcade", title: "Time Crisis"))
    }

    // MARK: - DuckStation cue shadowing

    private func media(_ path: String) -> ScannedMedia {
        ScannedMedia(
            directory: MediaDirectoryConfig(path: "/media"),
            url: URL(fileURLWithPath: path)
        )
    }

    func testCueShadowsMatchingBinAndImg() {
        let scanned = [
            media("/media/Game.cue"),
            media("/media/Game.bin"),
            media("/media/Game.img"),
            media("/media/Other.bin"),
        ]
        let result = CueSheet.droppingTracks(scanned, fs: FakeFS())
        XCTAssertEqual(result.map(\.url.lastPathComponent), ["Game.cue", "Other.bin"])
    }

    func testBinWithoutCueIsKept() {
        let scanned = [media("/media/Game.bin")]
        XCTAssertEqual(CueSheet.droppingTracks(scanned, fs: FakeFS()).count, 1)
    }

    func testCueFileLinesParseQuotedAndBare() {
        let text = "FILE \"Time Crisis 2 (USA).bin\" BINARY\r\n  TRACK 01 MODE2/2352\nfile track2.bin BINARY\n"
        XCTAssertEqual(CueSheet.referencedFiles(in: text), ["Time Crisis 2 (USA).bin", "track2.bin"])
    }

    // MARK: - RPCS3 game folder detection

    func testDetectsRPCS3GameFolderLayouts() {
        let fs = FakeFS()
        fs.addDir("/games/BCUS98128")
        fs.addDir("/games/BCUS98128/PS3_GAME")
        fs.addDir("/games/BCUS98128/PS3_GAME/USRDIR")
        fs.addFile("/games/BCUS98128/PS3_GAME/USRDIR/EBOOT.BIN")
        fs.addDir("/games/NPEB01378")
        fs.addFile("/games/NPEB01378/EBOOT.BIN")
        fs.addDir("/games/NotAGame")

        XCTAssertTrue(RPCS3Provider.isGameFolder(URL(fileURLWithPath: "/games/BCUS98128"), fs: fs))
        XCTAssertTrue(RPCS3Provider.isGameFolder(URL(fileURLWithPath: "/games/NPEB01378"), fs: fs))
        XCTAssertFalse(RPCS3Provider.isGameFolder(URL(fileURLWithPath: "/games/NotAGame"), fs: fs))
    }

    // MARK: - Emulator config parsers

    func testPCSX2RecentIsoParserExtractsDirectories() {
        let ini = """
        [UI]
        ConfirmShutdown=false

        [RecentIso]
        Filename0=/Volumes/media/ps2/Gran Turismo 4.iso
        Filename1=/Volumes/media/ps2/Time Crisis 3.iso

        [Folders]
        UseDefaultBios=true
        """
        let dirs = PCSX2RecentIsoParser.directoryPaths(ini)
        XCTAssertEqual(dirs, ["/Volumes/media/ps2", "/Volumes/media/ps2"])
    }

    func testDuckStationGameListParserExtractsPaths() {
        let ini = """
        [Main]
        SettingsVersion=4

        [GameList]
        Paths = /games/psx
        RecursivePaths = /games/psx-extra|/games/psx-more
        """
        let dirs = DuckStationGameListParser.directoryPaths(ini)
        XCTAssertEqual(dirs, ["/games/psx", "/games/psx-extra", "/games/psx-more"])
    }

    func testRPCS3GamesYMLParserExtractsLibraryRoots() {
        let yaml = """
        # games list
        BCUS98128: /Volumes/media/ps3/BCUS98128
        NPEB01378: /Volumes/media/ps3/NPEB01378
        """
        let dirs = RPCS3GamesYMLParser.libraryDirectories(yaml)
        XCTAssertEqual(dirs, ["/Volumes/media/ps3", "/Volumes/media/ps3"])
    }

    func testRPCS3GamesYMLParserUsesGrandparentForISOs() {
        let yaml = """
        BCUS98132: /Volumes/media/ps3/Heavenly Sword (USA)/Heavenly Sword (USA).iso
        """
        let dirs = RPCS3GamesYMLParser.libraryDirectories(yaml)
        XCTAssertEqual(dirs, ["/Volumes/media/ps3"])
    }

    func testRPCS3GamesYMLParserSkipsNonPathValues() {
        let yaml = """
        game_list_version: 2
        """
        XCTAssertEqual(RPCS3GamesYMLParser.libraryDirectories(yaml), [])
    }

    // MARK: - Detection in /Applications

    func testDetectsAppBundleInApplications() {
        let fs = FakeFS()
        fs.executablePaths = ["/Applications/DuckStation.app/Contents/MacOS/duckstation-qt"]
        fs.addDir("/Applications/DuckStation.app")
        fs.addDir("/Applications/DuckStation.app/Contents")
        fs.addDir("/Applications/DuckStation.app/Contents/MacOS")
        fs.addFile("/Applications/DuckStation.app/Contents/MacOS/duckstation-qt")

        let detected = EmulatorDetector.detect(fs: fs)

        let duck = detected.first { $0.id == "duckstation" }
        XCTAssertNotNil(duck)
        XCTAssertEqual(duck?.executable, "/Applications/DuckStation.app/Contents/MacOS/duckstation-qt")
        XCTAssertEqual(duck?.extraArgs, ["-fullscreen"])
    }
}

/// Minimal in-memory FileSystem with executable-path support.
final class FakeFS: FileSystem, @unchecked Sendable {
    private var files: Set<String> = []
    private var dirs: Set<String> = []
    private var data: [String: Data] = [:]
    var executablePaths: Set<String> = []

    func addFile(_ path: String) { files.insert(path) }
    func addDir(_ path: String) { dirs.insert(path) }

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        if files.contains(path) {
            isDirectory?.pointee = false
            return true
        }
        if dirs.contains(path) {
            isDirectory?.pointee = true
            return true
        }
        return false
    }

    func isExecutableFile(atPath path: String) -> Bool {
        executablePaths.contains(path) || files.contains(path)
    }

    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        let prefix = url.path.hasSuffix("/") ? url.path : url.path + "/"
        return files
            .filter { $0.hasPrefix(prefix) && $0 != prefix }
            .map { URL(fileURLWithPath: $0) }
            .sorted { $0.path < $1.path }
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        dirs.insert(url.path)
    }

    func removeItem(at url: URL) throws {
        files.remove(url.path)
    }

    func readData(from url: URL) throws -> Data {
        data[url.path] ?? Data()
    }

    func writeData(_ newData: Data, to url: URL, options: Data.WritingOptions) throws {
        data[url.path] = newData
        files.insert(url.path)
    }
}
