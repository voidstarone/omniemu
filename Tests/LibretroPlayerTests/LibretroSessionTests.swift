import XCTest
@testable import LibretroPlayerLib

final class LibretroSessionTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private var saveFile: URL { directory.appendingPathComponent("Saves/game.srm") }

    private func options(game contents: String = "GAME", core: URL? = nil) throws -> PlayerOptions {
        let game = directory.appendingPathComponent("game.fake")
        try Data(contents.utf8).write(to: game)
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let core = core ?? products.appendingPathComponent("libFakeLibretroCore.dylib")
        return try PlayerOptions(arguments: ["--core", core.path, "--game", game.path], support: directory)
    }

    func testRunsFramesWithVideoAudioInputAndOptions() throws {
        let session = try LibretroSession(options: options())
        defer { try? session.close() }
        XCTAssertEqual(session.coreName, "Fake")
        XCTAssertEqual(session.framesPerSecond, 50)
        XCTAssertEqual(session.sampleRate, 400)

        session.joypads = [JoypadState([.a, .start])]
        let audio = session.runFrame()

        XCTAssertEqual(audio, Array(0 ..< 14) + [100, -100])
        XCTAssertEqual(session.frame.width, 4)
        XCTAssertEqual(session.frame.height, 2)
        XCTAssertEqual(session.aspectRatio, 2)
        // Buttons, then whether the core got its option's default; the row
        // padding is gone.
        XCTAssertEqual(session.frame.pixels, [0x108, 1, 2, 3, 16, 17, 18, 19].map { $0 | 0xFF00_0000 })
    }

    func testBatteryMemorySurvivesARestart() throws {
        let options = try options()
        let first = try LibretroSession(options: options)
        for _ in 0 ..< 3 { _ = first.runFrame() }
        try first.close()
        XCTAssertEqual(try Data(contentsOf: saveFile).first, 3)

        let second = try LibretroSession(options: options)
        _ = second.runFrame()
        try second.close()
        XCTAssertEqual(try Data(contentsOf: saveFile).first, 4)
    }

    func testUntouchedGameLeavesNoSave() throws {
        try LibretroSession(options: options()).close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: saveFile.path))
    }

    func testSaveOfTheWrongSizeIsRefusedAndKept() throws {
        let options = try options()
        try FileManager.default.createDirectory(
            at: saveFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([1, 2, 3]).write(to: saveFile)
        XCTAssertThrowsError(try LibretroSession(options: options)) {
            XCTAssertEqual($0 as? LibretroError, .saveSizeMismatch(file: self.saveFile.path, expected: 16, found: 3))
        }
        XCTAssertEqual(try Data(contentsOf: saveFile), Data([1, 2, 3]))
    }

    func testShortSaveLoadsOnlyWhereTheCoreAnnouncesTooMuch() throws {
        var options = try options()
        let first = try LibretroSession(options: options)
        for _ in 0 ..< 3 { _ = first.runFrame() }
        try first.close()
        let full = try Data(contentsOf: saveFile)
        try full.dropLast().write(to: saveFile)
        XCTAssertThrowsError(try LibretroSession(options: options))

        options.allowsShortSaves = true
        let second = try LibretroSession(options: options)
        _ = second.runFrame()
        try second.close()
        XCTAssertEqual(try Data(contentsOf: saveFile).first, 4)

        try (full + [0]).write(to: saveFile)
        XCTAssertThrowsError(try LibretroSession(options: options), "a longer one would lose data")
    }

    func testGunAndDeviceReachTheCore() throws {
        var options = try options()
        options.devices = [1: 262]
        let session = try LibretroSession(options: options)
        defer { try? session.close() }
        var gun = GunState(x: 1, y: -1)
        gun.trigger = true
        var second = GunState()
        second.start = true
        session.guns = [gun, second]
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels.suffix(4), [262, 0x7FFF, 0x8001, 0b101].map { $0 | 0xFF00_0000 })
    }

    func testStatesGoBackAndResetStartsOver() throws {
        let session = try LibretroSession(options: options())
        for _ in 0 ..< 3 { _ = session.runFrame() }
        let state = try session.state()
        for _ in 0 ..< 5 { _ = session.runFrame() }
        try session.load(state: state)
        XCTAssertEqual(try session.state().first, 3)
        XCTAssertThrowsError(try session.load(state: Data([1]))) {
            XCTAssertEqual($0 as? LibretroError, .stateRejected)
        }
        session.reset()
        XCTAssertEqual(try session.state().first, 0)
        try session.close()
        XCTAssertThrowsError(try session.state())
    }

    func testCoreOptionsOverrideDefaults() throws {
        var options = try options()
        options.coreOptions = ["fake_speed": "fast"]
        let session = try LibretroSession(options: options)
        defer { try? session.close() }
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels[1], 0xFF00_0000)
    }

    func testUnreadableGameIsReported() throws {
        let options = try options()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: options.game.path)
        XCTAssertThrowsError(try LibretroSession(options: options)) {
            guard case .cannotReadGame = $0 as? LibretroError else { return XCTFail("\($0)") }
        }
    }

    /// Zips `files` into game.zip and points the options at it.
    private func zipped(_ files: [String: String]) throws -> PlayerOptions {
        let folder = directory.appendingPathComponent("contents/sub", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, contents) in files {
            try Data(contents.utf8).write(to: folder.appendingPathComponent(name))
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder.deletingLastPathComponent()
        zip.arguments = ["-q", "-r", directory.appendingPathComponent("game.zip").path, "sub"]
        try zip.run()
        zip.waitUntilExit()
        var options = try options()
        options.game = directory.appendingPathComponent("game.zip")
        return options
    }

    func testRunsTheGameInsideAZipAndNamesTheSaveAfterTheZip() throws {
        // The core refuses "BAD", so the larger file must be the one picked.
        let session = try LibretroSession(options: zipped([
            "notes.fake": "BAD", "Game [!] (é).FAKE": "GAME DATA", "long.txt": "something else entirely",
        ]))
        let unpacked = session.gameFile.url
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpacked.path))
        _ = session.runFrame()
        try session.close()
        XCTAssertEqual(try Data(contentsOf: saveFile).first, 1)
        // The session is still alive, as it is when the player exits.
        XCTAssertFalse(FileManager.default.fileExists(atPath: unpacked.deletingLastPathComponent().path))
        withExtendedLifetime(session) {}
    }

    func testZipWithoutAGameIsReported() throws {
        XCTAssertThrowsError(try LibretroSession(options: zipped(["readme.txt": "hello"]))) {
            XCTAssertEqual($0 as? LibretroError, .noGameInArchive("game.zip"))
        }
    }

    func testDamagedZipIsReported() throws {
        var options = try options()
        options.game = directory.appendingPathComponent("game.zip")
        try Data("not a zip".utf8).write(to: options.game)
        XCTAssertThrowsError(try LibretroSession(options: options)) {
            XCTAssertEqual($0 as? LibretroError, .damagedArchive("game.zip"))
        }
    }

    func testRejectedGameFreesTheCoreForAnother() throws {
        XCTAssertThrowsError(try LibretroSession(options: options(game: "BAD"))) {
            XCTAssertEqual($0 as? LibretroError, .gameRejected("game.fake"))
        }
        try LibretroSession(options: options()).close()
    }

    func testOnlyOneSessionAtATime() throws {
        let session = try LibretroSession(options: options())
        defer { try? session.close() }
        XCTAssertThrowsError(try LibretroSession(options: options())) {
            XCTAssertEqual($0 as? LibretroError, .anotherSessionRunning)
        }
    }

    func testCoreCanAskToQuit() throws {
        let session = try LibretroSession(options: options(game: "END"))
        defer { try? session.close() }
        XCTAssertFalse(session.wantsToQuit)
        _ = session.runFrame()
        XCTAssertTrue(session.wantsToQuit)
    }

    func testLibraryThatIsNoCoreIsReported() throws {
        let library = URL(fileURLWithPath: "/usr/lib/libz.1.dylib")
        XCTAssertThrowsError(try LibretroSession(options: options(core: library))) {
            XCTAssertEqual($0 as? LibretroError, .missingSymbol("retro_set_environment"))
        }
    }
}
