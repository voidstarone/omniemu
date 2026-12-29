import XCTest
@testable import OmniEmu

final class PCSX2ControllerDBTests: XCTestCase {
    private var fs: FakeFS!
    private var userDB: URL!
    private var bundledDB: URL!

    override func setUp() {
        super.setUp()
        fs = FakeFS()
        fs.addDir("/pcsx2")
        userDB = URL(fileURLWithPath: "/pcsx2/game_controller_db.txt", isDirectory: false)
        bundledDB = URL(fileURLWithPath: "/pcsx2/bundled.txt", isDirectory: false)
        fs.write(bundledDB.path, "# bundled\nguid1,Pad One,a:b0,platform:Mac OS X,\n")
    }

    override func tearDown() {
        fs = nil
        userDB = nil
        bundledDB = nil
        super.tearDown()
    }

    private func writer() -> PCSX2ControllerDBWriter {
        PCSX2ControllerDBWriter(databaseURL: userDB, bundledDatabaseURL: bundledDB, fileSystem: fs)
    }

    private func readUserDB() throws -> String {
        try XCTUnwrap(fs.string(atPath: userDB.path))
    }

    func testCreatesManagedCopyOfBundledDBWithReaperPads() throws {
        writer().install()
        let text = try readUserDB()
        XCTAssertTrue(text.hasPrefix(PCSX2ControllerDBWriter.managedHeader + "\n# bundled\nguid1,Pad One"))
        XCTAssertTrue(text.contains(GunSDLIdentity.padGuid(slot: 1) + ",RS3 Reaper P1,platform:Mac OS X,"))
        XCTAssertTrue(text.contains(GunSDLIdentity.padGuid(slot: 2) + ",RS3 Reaper P2,platform:Mac OS X,"))
    }

    func testManagedCopyFollowsBundledUpdatesWithoutDuplicatingBlock() throws {
        writer().install()
        fs.write(bundledDB.path, "# bundled v2\n")
        writer().install()
        let text = try readUserDB()
        XCTAssertTrue(text.contains("# bundled v2"))
        XCTAssertFalse(text.contains("Pad One"))
        XCTAssertEqual(text.components(separatedBy: PCSX2ControllerDBWriter.blockBegin).count, 2)
    }

    func testReplacesWhatWasWrittenWhenTheAppWasCalledMamer() throws {
        let block = "# --- Mamer RS3 Reaper gun pads begin ---\nold pad\n# --- Mamer RS3 Reaper gun pads end ---\n"
        fs.write(userDB.path, "# mine\n" + block)
        writer().install()
        XCTAssertTrue(try readUserDB().hasPrefix("# mine\n"))
        XCTAssertFalse(try readUserDB().contains("old pad"))

        fs.write(userDB.path, "# Managed by Mamer: PCSX2 bundled controller DB.\nstale\n" + block)
        writer().install()
        XCTAssertTrue(try readUserDB().hasPrefix(PCSX2ControllerDBWriter.managedHeader))
        XCTAssertFalse(try readUserDB().contains("stale"))
    }

    func testUserOwnedFileOnlyGetsTheBlock() throws {
        fs.write(userDB.path, "# mine\nguidX,My Pad,a:b0,\n")
        writer().install()
        writer().install()
        let text = try readUserDB()
        XCTAssertTrue(text.hasPrefix("# mine\nguidX,My Pad,a:b0,\n"))
        XCTAssertFalse(text.contains("Pad One"))
        XCTAssertEqual(text.components(separatedBy: PCSX2ControllerDBWriter.blockBegin).count, 2)
        XCTAssertTrue(text.contains("RS3 Reaper P2"))
    }

    func testMissingBundledDBWritesNothing() throws {
        try fs.removeItem(at: bundledDB)
        writer().install()
        XCTAssertFalse(fs.fileExists(atPath: userDB.path))
    }

    func testBundledPathDerivesFromExecutable() {
        XCTAssertEqual(
            PCSX2ControllerDBWriter.bundledDatabaseURL(executable: "/Applications/PCSX2.app/Contents/MacOS/PCSX2").path,
            "/Applications/PCSX2.app/Contents/Resources/game_controller_db.txt"
        )
    }
}
