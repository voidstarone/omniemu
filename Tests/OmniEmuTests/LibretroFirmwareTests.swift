import CryptoKit
import XCTest
@testable import OmniEmu

final class LibretroFirmwareTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: root.appendingPathComponent("ps1/bios"), withIntermediateDirectories: true)
        try fs.createDirectory(at: root.appendingPathComponent("ps1/games"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fs.removeItem(at: root)
    }

    func testFindsTheBIOSByContentsBesideTheGames() throws {
        let bios = Data(repeating: 7, count: 512 * 1024)
        try fs.writeData(bios, to: root.appendingPathComponent("ps1/bios/Any Name (USA).rom"), options: [])
        try fs.writeData(Data(repeating: 8, count: 512 * 1024), to: root.appendingPathComponent("ps1/bios/other.bin"), options: [])
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "psx"))
        let md5 = Insecure.MD5.hash(data: bios).map { String(format: "%02x", $0) }.joined()
        system.firmware = [
            LibretroFirmware(fileName: "absent.bin", md5: "0"),
            LibretroFirmware(fileName: "expected.bin", md5: md5),
        ]
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)
        XCTAssertFalse(store.isReady(system))
        store.collect(for: system, near: [root.appendingPathComponent("ps1/games")])
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try fs.readData(from: root.appendingPathComponent("System/expected.bin")), bios)
    }

    func testAnyVersionDoesWhenNoListedOneIsFound() throws {
        let other = Data("....ROMVER".utf8) + Data(count: 4 * 1024 * 1024 - 10)
        try fs.writeData(other, to: root.appendingPathComponent("ps1/bios/japan.bin"), options: [])
        try fs.writeData(Data(count: 4 * 1024 * 1024), to: root.appendingPathComponent("ps1/bios/a game.bin"), options: [])
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "ps2"))
        system.firmwareFolders = []
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)
        store.collect(for: system, near: [root.appendingPathComponent("ps1/games")])
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try fs.readData(from: root.appendingPathComponent("System/pcsx2/bios/ps2.bin")), other)

        let listed = LibretroFirmware(fileName: "pcsx2/bios/listed.bin", containing: "....ROMVER", size: other.count)
        XCTAssertTrue(listed.matches(other))
        XCTAssertFalse(listed.matches(other.dropLast()))
    }

    func testTakesTheSystemSoftwareRPCS3Installed() throws {
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "ps3"))
        let data = root.appendingPathComponent("rpcs3")
        system.firmwareFolders = [data.path]
        let member = "dev_flash/sys/external/liblv2.sprx"
        let library = data.appendingPathComponent(member)
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)
        // The core leaves the bare folder behind when it has no software.
        try fs.createDirectory(at: root.appendingPathComponent("System/rpcs3/dev_flash"), withIntermediateDirectories: true)
        store.collect(for: system, near: [])
        XCTAssertFalse(store.isReady(system))

        try fs.createDirectory(at: library.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(Data("lv2".utf8), to: library, options: [])
        store.collect(for: system, near: [])
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try fs.readData(from: root.appendingPathComponent("System/rpcs3/\(member)")), Data("lv2".utf8))
        XCTAssertTrue(fs.fileExists(atPath: library.path), "RPCS3 keeps its own")
    }

    func testTakesSonysUpdateFile() throws {
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "ps3"))
        system.firmwareFolders = []
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)
        let fake = root.appendingPathComponent("ps1/games/PS3UPDAT.PUP")
        try fs.writeData(Data("nope".utf8), to: fake, options: [])
        XCTAssertFalse(store.add([fake], for: system))
        let update = root.appendingPathComponent("ps1/bios/PS3 4.93.PUP")
        try fs.writeData(Data("SCEUF....".utf8), to: update, options: [])
        XCTAssertTrue(store.add([update], for: system))
        XCTAssertTrue(fs.fileExists(atPath: root.appendingPathComponent("System/rpcs3/PS3UPDAT.PUP").path))
    }

    /// A console whose three BIOS files are known by their contents.
    private func makeSystem() throws -> (system: LibretroSystem, usa: Data) {
        let usa = Data(repeating: 7, count: 512 * 1024)
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "psx"))
        let md5 = Insecure.MD5.hash(data: usa).map { String(format: "%02x", $0) }.joined()
        system.firmware = [
            LibretroFirmware(fileName: "japan.bin", md5: "0", region: "Japan"),
            LibretroFirmware(fileName: "usa.bin", md5: md5, region: "USA"),
        ]
        system.firmwareFolders = []
        return (system, usa)
    }

    func testTakesAChosenFileOrFolderAndRefusesOthers() throws {
        let (system, usa) = try makeSystem()
        let good = root.appendingPathComponent("ps1/bios/mine.rom")
        let bad = root.appendingPathComponent("ps1/games/wrong.bin")
        try fs.writeData(usa, to: good, options: [])
        try fs.writeData(Data(repeating: 1, count: 512 * 1024), to: bad, options: [])
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)

        XCTAssertFalse(store.add([bad], for: system), "right size, wrong contents")
        XCTAssertFalse(store.isReady(system))
        XCTAssertTrue(store.add([good], for: system))
        XCTAssertEqual(store.installed(for: system).map(\.region), ["USA"])
        XCTAssertTrue(store.add([good], for: system), "choosing it again is no error")
        XCTAssertFalse(store.add([bad], for: system), "an installed one does not make another file right")

        let other = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("Other"), files: fs)
        XCTAssertTrue(other.add([root.appendingPathComponent("ps1")], for: system), "a folder with a bios folder")
    }

    func testFindsABIOSThatIsAnArchive() throws {
        let bios = Data("PK..sm1.sm1..".utf8)
        try fs.writeData(bios, to: root.appendingPathComponent("ps1/bios/NeoGeo.zip"), options: [])
        try fs.writeData(Data("PK..201-m1.bin".utf8), to: root.appendingPathComponent("ps1/games/mslug.zip"), options: [])
        let system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "neogeo"))
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"), files: fs)
        XCTAssertFalse(store.add([root.appendingPathComponent("ps1/games/mslug.zip")], for: system))
        store.collect(for: system, near: [root.appendingPathComponent("ps1/games")])
        XCTAssertEqual(try fs.readData(from: root.appendingPathComponent("System/fbneo/neogeo.zip")), bios)

        let renamed = root.appendingPathComponent("my bios.zip")
        try fs.writeData(bios, to: renamed, options: [])
        let other = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("Other"), files: fs)
        XCTAssertTrue(other.add([renamed], for: system))
        XCTAssertTrue(other.isReady(system))
    }

    func testConsolesWithoutFirmwareAreReady() throws {
        let store = LibretroFirmwareStoreImpl(directory: root, files: fs)
        XCTAssertTrue(store.isReady(try XCTUnwrap(LibretroSystem.system(forConsoleKey: "n64"))))
    }
}
