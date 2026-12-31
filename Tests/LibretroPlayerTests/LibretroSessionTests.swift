import XCTest
@testable import LibretroPlayerLib

final class LibretroSessionTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try scratchFolder()
    }

    /// Cores and unzip open the files themselves, so they are real ones.
    private func makeSession(_ options: PlayerOptions, room: RoomSenses = RoomSenses()) throws -> LibretroSession {
        try LibretroSession(options: options, disk: RealDisk.files, unpacker: GameArchiveUnpackerImpl(), room: room)
    }

    private var saveFile: URL { directory.appendingPathComponent("Saves/game.srm") }

    private func options(game contents: String = "GAME", core: URL? = nil) throws -> PlayerOptions {
        let game = directory.appendingPathComponent("game.fake")
        try RealDisk.files.writeData(Data(contents.utf8), to: game, options: [])
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let core = core ?? products.appendingPathComponent("libFakeLibretroCore.dylib")
        return try PlayerOptions(arguments: ["--core", core.path, "--game", game.path], support: directory)
    }

    func testTheCoreTellsWhatTheWheelDoes() throws {
        for (game, forces) in [("WHEEL", WheelForces(centring: 0.5, damping: 0.25, push: -1, jolt: 1)), ("GAME", nil)] as [(String, WheelForces?)] {
            let session = try makeSession(options(game: game))
            _ = session.runFrame()
            XCTAssertTrue(session.hasWheelForces)
            XCTAssertEqual(session.wheelForces, forces, game)
            try session.close()
            XCTAssertNil(session.wheelForces, "after the end")
        }
    }

    func testTheCoreShakesControllers() throws {
        let session = try makeSession(options(game: "RUMBLE"))
        XCTAssertTrue(session.hasShakes)
        let start = try session.state()
        _ = session.runFrame()
        XCTAssertEqual(session.takeShakes(), [1, 0.5], "however short")
        _ = session.runFrame()
        XCTAssertEqual(session.takeShakes(), [0, 0.5], "it lasts")
        let middle = try session.state()
        try session.load(state: middle)
        XCTAssertEqual(session.takeShakes(), [], "the core may never end one from before")
        try session.load(state: start)
        _ = session.runFrame()
        session.reset()
        XCTAssertEqual(session.takeShakes(), [])
        try session.close()

        let still = try makeSession(options())
        _ = still.runFrame()
        XCTAssertFalse(still.hasShakes)
        XCTAssertEqual(still.takeShakes(), [])
        try still.close()
    }

    func testAComputersCoreHearsOfEveryKeyAndTheMouse() throws {
        let session = try makeSession(options(game: "KEY"))
        defer { try? session.close() }
        func row(_ keys: Set<Int>, buttons: Set<Int> = [], moved: Double = 0) -> [UInt32] {
            var held = KeysAndMouse(keys: keys, mouseButtons: buttons)
            held.motion.move(x: moved, y: 0)
            held.motion.nextFrame()
            session.computer = ComputerInput(held)
            _ = session.runFrame()
            return session.frame.pixels.suffix(4).map { $0 & 0xFF_FFFF }
        }
        // Shift goes down before the letter it is held for.
        XCTAssertEqual(row([0, 56]), [1 << 16 | 97, 2, 1, 0])
        XCTAssertEqual(row([0, 56], buttons: [0], moved: 7), [1 << 16 | 97, 2, 1, 1 << 16 | 7])
        XCTAssertEqual(row([56]), [1 << 16 | 97, 1, 0, 0])
        XCTAssertEqual(row([]), [304, 0, 0, 0])
    }

    func testTheCoreHearsTheMicrophone() throws {
        final class Whistle: MicrophoneReading {
            let sampleRate = 8000
            func read(into samples: UnsafeMutableBufferPointer<Int16>) -> Int {
                samples[0] = 5
                samples[1] = 6
                return 2
            }
        }
        let session = try makeSession(options(game: "MIC"), room: RoomSenses(microphone: Whistle()))
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels.suffix(4).map { $0 & 0xFF_FFFF }, [8000, 2, 5, 6])
        try session.close()
        XCTAssertThrowsError(try makeSession(options(game: "MIC")), "a console without one")
    }

    func testTheCoreSeesThroughTheCameraWhileItLooks() throws {
        final class Lamp: CameraLooking {
            var calls: [String] = []
            func start() { calls.append("start") }
            func stop() { calls.append("stop") }
            func takePicture() -> CameraPicture? {
                calls.append("take")
                return CameraPicture(width: 2, height: 1, pixels: [0x11_2233, 0x44_5566])
            }
        }
        let lamp = Lamp()
        let session = try makeSession(options(game: "CAM"), room: RoomSenses(camera: lamp))
        XCTAssertEqual(lamp.calls, [])
        _ = session.runFrame()
        XCTAssertEqual(lamp.calls, ["start"])
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels.suffix(4).map { $0 & 0xFF_FFFF }, [2, 1, 8, 0x44_5566])
        try session.close()
        XCTAssertEqual(lamp.calls, ["start", "take", "stop"])
        XCTAssertThrowsError(try makeSession(options(game: "CAM")), "a console without one")
    }

    func testRunsFramesWithVideoAudioInputAndOptions() throws {
        let session = try makeSession(options())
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
        let first = try makeSession(options)
        for _ in 0 ..< 3 { _ = first.runFrame() }
        try first.close()
        XCTAssertEqual(try RealDisk.files.readData(from: saveFile).first, 3)

        let second = try makeSession(options)
        _ = second.runFrame()
        try second.close()
        XCTAssertEqual(try RealDisk.files.readData(from: saveFile).first, 4)
    }

    func testUntouchedGameLeavesNoSave() throws {
        try makeSession(options()).close()
        XCTAssertFalse(RealDisk.files.fileExists(atPath: saveFile.path))
    }

    func testSaveOfTheWrongSizeIsRefusedAndKept() throws {
        let options = try options()
        try RealDisk.files.createDirectory(
            at: saveFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try RealDisk.files.writeData(Data([1, 2, 3]), to: saveFile, options: [])
        XCTAssertThrowsError(try makeSession(options)) {
            XCTAssertEqual($0 as? LibretroError, .saveSizeMismatch(file: self.saveFile.path, expected: 16, found: 3))
        }
        XCTAssertEqual(try RealDisk.files.readData(from: saveFile), Data([1, 2, 3]))
    }

    func testShortSaveLoadsOnlyWhereTheCoreAnnouncesTooMuch() throws {
        var options = try options()
        let first = try makeSession(options)
        for _ in 0 ..< 3 { _ = first.runFrame() }
        try first.close()
        let full = try RealDisk.files.readData(from: saveFile)
        try RealDisk.files.writeData(full.dropLast(), to: saveFile, options: [])
        XCTAssertThrowsError(try makeSession(options))

        options.allowsShortSaves = true
        let second = try makeSession(options)
        _ = second.runFrame()
        try second.close()
        XCTAssertEqual(try RealDisk.files.readData(from: saveFile).first, 4)

        try RealDisk.files.writeData((full + [0]), to: saveFile, options: [])
        XCTAssertThrowsError(try makeSession(options), "a longer one would lose data")
    }

    func testGunAndDeviceReachTheCore() throws {
        var options = try options()
        options.devices = [1: 262]
        let session = try makeSession(options)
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
        let session = try makeSession(options())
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

    func testAnotherDiscIsPutInWhileTheGameRuns() throws {
        let session = try makeSession(options(game: "DISC"))
        defer { try? session.close() }
        func byte(_ place: Int) throws -> UInt8 { try session.state()[place] }
        let drive = try XCTUnwrap(session.discDrive)
        drive.open()
        XCTAssertEqual(try byte(1), 1)
        XCTAssertFalse(drive.replaceDisc(with: URL(fileURLWithPath: "/g/x.cue")))
        XCTAssertTrue(drive.replaceDisc(with: URL(fileURLWithPath: "/g/b.cue")))
        drive.close()
        XCTAssertEqual(try byte(1), 0)
        XCTAssertEqual(try byte(2), UInt8(ascii: "b"))
        try session.close()
        XCTAssertNil(session.discDrive)

        let cartridge = try makeSession(options())
        defer { try? cartridge.close() }
        XCTAssertNil(cartridge.discDrive)
    }

    func testCoreOptionsOverrideDefaults() throws {
        var options = try options()
        options.coreOptions = ["fake_speed": "fast"]
        let session = try makeSession(options)
        defer { try? session.close() }
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels[1], 0xFF00_0000)
    }

    func testCoreOptionsChangeWhileTheGameRuns() throws {
        let session = try makeSession(options())
        defer { try? session.close() }
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels[1], 0xFF00_0001)
        session.change(coreOptions: ["fake_speed": "fast"])
        _ = session.runFrame()
        XCTAssertEqual(session.frame.pixels[1], 0xFF00_0000)
    }

    func testUnreadableGameIsReported() throws {
        let options = try options()
        XCTAssertEqual(chmod(options.game.path, 0), 0)
        XCTAssertThrowsError(try makeSession(options)) {
            guard case .cannotReadGame = $0 as? LibretroError else { return XCTFail("\($0)") }
        }
    }

    /// Zips `files` into game.zip and points the options at it.
    private func zipped(_ files: [String: String]) throws -> PlayerOptions {
        let folder = directory.appendingPathComponent("contents/sub", isDirectory: true)
        try RealDisk.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, contents) in files {
            try RealDisk.files.writeData(Data(contents.utf8), to: folder.appendingPathComponent(name), options: [])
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
        let session = try makeSession(zipped([
            "notes.fake": "BAD", "Game [!] (é).FAKE": "GAME DATA", "long.txt": "something else entirely",
        ]))
        let unpacked = session.gameFile.url
        XCTAssertTrue(RealDisk.files.fileExists(atPath: unpacked.path))
        _ = session.runFrame()
        try session.close()
        XCTAssertEqual(try RealDisk.files.readData(from: saveFile).first, 1)
        // The session is still alive, as it is when the player exits.
        XCTAssertFalse(RealDisk.files.fileExists(atPath: unpacked.deletingLastPathComponent().path))
        withExtendedLifetime(session) {}
    }

    func testZipWithoutAGameIsReported() throws {
        XCTAssertThrowsError(try makeSession(zipped(["readme.txt": "hello"]))) {
            XCTAssertEqual($0 as? LibretroError, .noGameInArchive("game.zip"))
        }
    }

    func testDamagedZipIsReported() throws {
        var options = try options()
        options.game = directory.appendingPathComponent("game.zip")
        try RealDisk.files.writeData(Data("not a zip".utf8), to: options.game, options: [])
        XCTAssertThrowsError(try makeSession(options)) {
            XCTAssertEqual($0 as? LibretroError, .damagedArchive("game.zip"))
        }
    }

    func testRejectedGameFreesTheCoreForAnother() throws {
        XCTAssertThrowsError(try makeSession(options(game: "BAD"))) {
            XCTAssertEqual($0 as? LibretroError, .gameRejected("game.fake"))
        }
        try makeSession(options()).close()
    }

    func testOnlyOneSessionAtATime() throws {
        let session = try makeSession(options())
        defer { try? session.close() }
        XCTAssertThrowsError(try makeSession(options())) {
            XCTAssertEqual($0 as? LibretroError, .anotherSessionRunning)
        }
    }

    func testCoreCanAskToQuit() throws {
        let session = try makeSession(options(game: "END"))
        defer { try? session.close() }
        XCTAssertFalse(session.wantsToQuit)
        _ = session.runFrame()
        XCTAssertTrue(session.wantsToQuit)
    }

    func testLibraryThatIsNoCoreIsReported() throws {
        let library = URL(fileURLWithPath: "/usr/lib/libz.1.dylib")
        XCTAssertThrowsError(try makeSession(options(core: library))) {
            XCTAssertEqual($0 as? LibretroError, .missingSymbol("retro_set_environment"))
        }
    }
}
