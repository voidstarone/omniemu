import XCTest
@testable import mamer

final class PCSX2ControllerDBTests: XCTestCase {
    private var directory: URL!
    private var userDB: URL!
    private var bundledDB: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        userDB = directory.appendingPathComponent("game_controller_db.txt")
        bundledDB = directory.appendingPathComponent("bundled.txt")
        try "# bundled\nguid1,Pad One,a:b0,platform:Mac OS X,\n".write(to: bundledDB, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func writer() -> PCSX2ControllerDBWriter {
        PCSX2ControllerDBWriter(databaseURL: userDB, bundledDatabaseURL: bundledDB)
    }

    func testCreatesManagedCopyOfBundledDBWithReaperPads() throws {
        writer().install()
        let text = try String(contentsOf: userDB, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(PCSX2ControllerDBWriter.managedHeader + "\n# bundled\nguid1,Pad One"))
        XCTAssertTrue(text.contains(GunSDLIdentity.padGuid(slot: 1) + ",RS3 Reaper P1,platform:Mac OS X,"))
        XCTAssertTrue(text.contains(GunSDLIdentity.padGuid(slot: 2) + ",RS3 Reaper P2,platform:Mac OS X,"))
    }

    func testManagedCopyFollowsBundledUpdatesWithoutDuplicatingBlock() throws {
        writer().install()
        try "# bundled v2\n".write(to: bundledDB, atomically: true, encoding: .utf8)
        writer().install()
        let text = try String(contentsOf: userDB, encoding: .utf8)
        XCTAssertTrue(text.contains("# bundled v2"))
        XCTAssertFalse(text.contains("Pad One"))
        XCTAssertEqual(text.components(separatedBy: PCSX2ControllerDBWriter.blockBegin).count, 2)
    }

    func testUserOwnedFileOnlyGetsTheBlock() throws {
        try "# mine\nguidX,My Pad,a:b0,\n".write(to: userDB, atomically: true, encoding: .utf8)
        writer().install()
        writer().install()
        let text = try String(contentsOf: userDB, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# mine\nguidX,My Pad,a:b0,\n"))
        XCTAssertFalse(text.contains("Pad One"))
        XCTAssertEqual(text.components(separatedBy: PCSX2ControllerDBWriter.blockBegin).count, 2)
        XCTAssertTrue(text.contains("RS3 Reaper P2"))
    }

    func testMissingBundledDBWritesNothing() throws {
        try FileManager.default.removeItem(at: bundledDB)
        writer().install()
        XCTAssertFalse(FileManager.default.fileExists(atPath: userDB.path))
    }

    func testBundledPathDerivesFromExecutable() {
        XCTAssertEqual(
            PCSX2ControllerDBWriter.bundledDatabaseURL(executable: "/Applications/PCSX2.app/Contents/MacOS/PCSX2").path,
            "/Applications/PCSX2.app/Contents/Resources/game_controller_db.txt"
        )
    }
}
