import XCTest
@testable import OmniEmu

/// A filesystem whose reads of one path fail while the file still exists,
/// like a permissions or I/O error; everything else is the wrapped fake.
private struct ReadFailingFS: FileSystem {
    let base: FakeFS
    let failingPath: String

    var temporaryDirectory: URL { base.temporaryDirectory }

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        base.fileExists(atPath: path, isDirectory: isDirectory)
    }

    func isExecutableFile(atPath path: String) -> Bool { base.isExecutableFile(atPath: path) }

    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        try base.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: options)
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try base.createDirectory(at: url, withIntermediateDirectories: createIntermediates)
    }

    func removeItem(at url: URL) throws { try base.removeItem(at: url) }

    func readData(from url: URL) throws -> Data {
        if url.path == failingPath { throw CocoaError(.fileReadNoPermission) }
        return try base.readData(from: url)
    }

    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        try base.writeData(data, to: url, options: options)
    }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        try base.createSymbolicLink(at: url, withDestinationURL: destinationURL)
    }

    func mountedVolumeRoots() -> Set<String> { base.mountedVolumeRoots() }
    func mountedNetworkRoots() -> Set<String> { base.mountedNetworkRoots() }
}

/// The three ways reading a user-owned config can go wrong must stay
/// apart, and none of them may end in the file being overwritten.
final class EmulatorConfigFileReaderTests: XCTestCase {
    private let notUTF8 = Data([0xFF, 0xFE, 0xFD, 0x80])

    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: false)
    }

    // MARK: - Reader classification

    func testMissingFileIsMissing() {
        let reader = EmulatorConfigFileReader(fileSystem: FakeFS())
        let result = reader.read(url("/cfg/a.ini"))
        XCTAssertEqual(result, .missing)
        XCTAssertFalse(result.fileExists)
        XCTAssertNil(result.text)
    }

    func testReadableFileYieldsItsText() {
        let fs = FakeFS()
        fs.write("/cfg/a.ini", "[A]\nx = 1\n")
        let result = EmulatorConfigFileReader(fileSystem: fs).read(url("/cfg/a.ini"))
        XCTAssertEqual(result, .text("[A]\nx = 1\n"))
        XCTAssertEqual(result.text, "[A]\nx = 1\n")
        XCTAssertTrue(result.fileExists)
    }

    func testEmptyFileIsEmptyTextNotMissing() {
        let fs = FakeFS()
        fs.addFile("/cfg/a.ini")
        XCTAssertEqual(EmulatorConfigFileReader(fileSystem: fs).read(url("/cfg/a.ini")), .text(""))
    }

    func testNonUTF8FileIsNotUTF8() throws {
        let fs = FakeFS()
        try fs.writeData(notUTF8, to: url("/cfg/a.ini"), options: [])
        let result = EmulatorConfigFileReader(fileSystem: fs).read(url("/cfg/a.ini"))
        XCTAssertEqual(result, .notUTF8)
        XCTAssertTrue(result.fileExists)
        XCTAssertNil(result.text)
    }

    func testExistingButUnreadableFileIsUnreadable() {
        let fs = FakeFS()
        fs.write("/cfg/a.ini", "secret")
        let reader = EmulatorConfigFileReader(fileSystem: ReadFailingFS(base: fs, failingPath: "/cfg/a.ini"))
        let result = reader.read(url("/cfg/a.ini"))
        guard case .unreadable = result else {
            return XCTFail("expected .unreadable, got \(result)")
        }
        XCTAssertTrue(result.fileExists)
        XCTAssertNil(result.text)
    }

    // MARK: - Writers refuse to overwrite what they cannot read

    func testControllerDBWriterLeavesNonUTF8UserFileAlone() throws {
        let fs = FakeFS()
        let userDB = url("/pcsx2/game_controller_db.txt")
        let bundled = url("/pcsx2/bundled.txt")
        fs.write(bundled.path, "# bundled\n")
        try fs.writeData(notUTF8, to: userDB, options: [])

        PCSX2ControllerDBWriter(databaseURL: userDB, bundledDatabaseURL: bundled, fileSystem: fs).install()

        XCTAssertEqual(try fs.readData(from: userDB), notUTF8)
    }

    func testControllerDBWriterLeavesUnreadableUserFileAlone() throws {
        let fs = FakeFS()
        let userDB = url("/pcsx2/game_controller_db.txt")
        let bundled = url("/pcsx2/bundled.txt")
        fs.write(bundled.path, "# bundled\n")
        fs.write(userDB.path, "# mine\nguidX,My Pad,a:b0,\n")
        let failing = ReadFailingFS(base: fs, failingPath: userDB.path)

        PCSX2ControllerDBWriter(databaseURL: userDB, bundledDatabaseURL: bundled, fileSystem: failing).install()

        XCTAssertEqual(fs.string(atPath: userDB.path), "# mine\nguidX,My Pad,a:b0,\n")
    }

    func testControllerDBWriterDoesNotGenerateFromUnreadableBundledDB() throws {
        let fs = FakeFS()
        let userDB = url("/pcsx2/game_controller_db.txt")
        let bundled = url("/pcsx2/bundled.txt")
        try fs.writeData(notUTF8, to: bundled, options: [])

        PCSX2ControllerDBWriter(databaseURL: userDB, bundledDatabaseURL: bundled, fileSystem: fs).install()

        XCTAssertFalse(fs.fileExists(atPath: userDB.path))
    }

    func testPCSX2IniThatIsNotUTF8IsLeftUntouchedWithoutBackup() throws {
        let fs = FakeFS()
        let ini = url("/pcsx2/inis/PCSX2.ini")
        try fs.writeData(notUTF8, to: ini, options: [])
        let writer = PCSX2GunConfigWriter(iniURL: ini, fileSystem: fs)

        writer.install()

        XCTAssertEqual(try fs.readData(from: ini), notUTF8)
        XCTAssertFalse(fs.fileExists(atPath: writer.backupURL.path))
    }

    func testDuckStationFileThatIsNotUTF8CountsAsUnmanagedAndSurvives() throws {
        let fs = FakeFS()
        let directory = url("/duck/gamesettings")
        let file = directory.appendingPathComponent("SLUS-00481.ini")
        try fs.writeData(notUTF8, to: file, options: [])
        let writer = DuckStationGunConfigWriter(settingsDirectory: directory, fileSystem: fs)
        let game = GameDefinition.fixture(shortName: "pb", serial: "SLUS-00481")

        writer.write(for: game, lightGuns: true)
        XCTAssertEqual(try fs.readData(from: file), notUTF8)

        writer.write(for: game, lightGuns: false)
        XCTAssertTrue(fs.fileExists(atPath: file.path))
        XCTAssertEqual(try fs.readData(from: file), notUTF8)
    }

    // MARK: - Shared protocol

    func testBothGunWritersConformToTheConfiguratorProtocol() {
        let fs = FakeFS()
        let configurators: [EmulatorGunConfigurator] = [
            DuckStationGunConfigWriter(settingsDirectory: url("/duck"), fileSystem: fs),
            PCSX2GunConfigWriter(iniURL: url("/pcsx2/PCSX2.ini"), fileSystem: fs),
            PCSX2ControllerDBWriter(
                databaseURL: url("/pcsx2/db.txt"),
                bundledDatabaseURL: url("/pcsx2/bundled.txt"),
                fileSystem: fs
            ),
        ]
        XCTAssertEqual(configurators.count, 3)
    }

    func testDuckStationConfiguratorWritesPerGameFileThroughTheProtocol() {
        let fs = FakeFS()
        let directory = url("/duck/gamesettings")
        let configurator: EmulatorGunConfigurator = DuckStationGunConfigWriter(settingsDirectory: directory, fileSystem: fs)
        let game = GameDefinition.fixture(shortName: "pb", serial: "SLUS-00481")

        configurator.prepareForLaunch(of: game, lightGuns: true)
        XCTAssertTrue(fs.fileExists(atPath: directory.appendingPathComponent("SLUS-00481.ini").path))

        configurator.prepareForLaunch(of: game, lightGuns: false)
        XCTAssertFalse(fs.fileExists(atPath: directory.appendingPathComponent("SLUS-00481.ini").path))
    }

    func testPCSX2ConfiguratorInstallsGlobalSectionsIgnoringTheGame() throws {
        let fs = FakeFS()
        let ini = url("/pcsx2/inis/PCSX2.ini")
        fs.write(ini.path, "[USB1]\nType = None\n")
        let configurator: EmulatorGunConfigurator = PCSX2GunConfigWriter(iniURL: ini, fileSystem: fs)

        configurator.prepareForLaunch(of: .fixture(shortName: "any"), lightGuns: false)

        XCTAssertTrue(try XCTUnwrap(fs.string(atPath: ini.path)).contains("Type = guncon2"))
    }
}
