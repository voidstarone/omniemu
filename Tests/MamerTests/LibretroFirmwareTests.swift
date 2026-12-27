import CryptoKit
import XCTest
@testable import mamer

final class LibretroFirmwareTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("ps1/bios"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("ps1/games"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testFindsTheBIOSByContentsBesideTheGames() throws {
        let bios = Data(repeating: 7, count: 512 * 1024)
        try bios.write(to: root.appendingPathComponent("ps1/bios/Any Name (USA).rom"))
        try Data(repeating: 8, count: 512 * 1024).write(to: root.appendingPathComponent("ps1/bios/other.bin"))
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "psx"))
        let md5 = Insecure.MD5.hash(data: bios).map { String(format: "%02x", $0) }.joined()
        system.firmware = [
            LibretroFirmware(fileName: "absent.bin", md5: "0"),
            LibretroFirmware(fileName: "expected.bin", md5: md5),
        ]
        let store = LibretroFirmwareStoreImpl(directory: root.appendingPathComponent("System"))
        XCTAssertFalse(store.isReady(system))
        store.collect(for: system, near: [root.appendingPathComponent("ps1/games")])
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("System/expected.bin")), bios)
    }

    func testConsolesWithoutFirmwareAreReady() throws {
        let store = LibretroFirmwareStoreImpl(directory: root)
        XCTAssertTrue(store.isReady(try XCTUnwrap(LibretroSystem.system(forConsoleKey: "n64"))))
    }
}
