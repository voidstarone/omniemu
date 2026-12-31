import CLibretro
import XCTest
@testable import LibretroPlayerLib
import PlayerControl

final class PlayerOptionsTests: XCTestCase {
    private let support = URL(fileURLWithPath: "/support")

    func testDefaultsAndOverrides() throws {
        let plain = try PlayerOptions(arguments: ["--core", "/c.dylib", "--game", "/g.nes"], support: support)
        XCTAssertEqual(plain.savesDirectory.path, "/support/Saves")
        XCTAssertEqual(plain.systemDirectory.path, "/support/System")

        let full = try PlayerOptions(
            arguments: ["--game", "/g.nes", "--saves", "/s", "--system", "/b", "--core", "/c.dylib"],
            support: support
        )
        XCTAssertEqual(full.savesDirectory.path, "/s")
        XCTAssertEqual(full.systemDirectory.path, "/b")
    }

    /// macOS reads the language from the same arguments.
    func testLanguageForMacOSIsNotAnUnknownOption() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g.nes"] + PlayerLanguage.arguments("ja"), support: support
        )
        XCTAssertEqual(options.game.path, "/g.nes")
    }

    func testGunsStatesAndCoreSetup() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g/A.B (U).nes", "--states", "/st", "--guns", "--resume",
                        "--device", "1=516", "--device", "2=772", "--option", "a=b=c"],
            support: support
        )
        XCTAssertTrue(options.usesGuns)
        XCTAssertTrue(options.resumes)
        XCTAssertEqual(options.gunKind, .plain)
        XCTAssertEqual(options.devices, [1: 516, 2: 772])
        XCTAssertEqual(options.coreOptions, ["a": "b=c"])
        XCTAssertEqual(options.stateFiles.quick.path, "/st/A.B (U).state")
        XCTAssertEqual(options.stateFiles.suspended.path, "/st/A.B (U).suspended.state")
        XCTAssertEqual(options.stateFiles.timer.path, "/st/A.B (U).timer")
        XCTAssertNil(options.stateFiles.sharedTimer)
        let disc = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g/Game (Disc 2).cue", "--states", "/st", "--disc-set", "game",
                        "--disc", "1=/g/Game (Disc 1).cue", "--disc", "2=/g/Game (Disc 2).cue"], support: support
        )
        XCTAssertEqual(disc.firstDisc, 2)
        XCTAssertEqual(disc.timerFiles.mapValues(\.path), [
            .allDiscs: "/st/game.discs.timer", .disc(1): "/st/Game (Disc 1).timer", .disc(2): "/st/Game (Disc 2).timer",
        ])
        XCTAssertEqual(options.timerFiles.keys.map { $0 }, [.disc(1)])
        XCTAssertEqual(disc.stateFiles.sharedTimer?.path, "/st/game.discs.timer")
        XCTAssertThrowsError(try PlayerOptions(arguments: ["--disc-set", "../a"], support: support))
        XCTAssertThrowsError(try PlayerOptions(arguments: ["--device", "one=2"], support: support)) {
            XCTAssertEqual($0 as? PlayerOptions.ParseError, .malformed("--device one=2"))
        }
    }

    func testBadArguments() {
        func error(_ arguments: [String]) -> PlayerOptions.ParseError? {
            do {
                _ = try PlayerOptions(arguments: arguments, support: support)
                return nil
            } catch {
                return error as? PlayerOptions.ParseError
            }
        }
        XCTAssertEqual(error(["--game", "/g"]), .missing("--core"))
        XCTAssertEqual(error(["--core", "/c"]), .missing("--game"))
        XCTAssertEqual(error(["--core"]), .missingValue("--core"))
        XCTAssertEqual(error(["--nope"]), .unknown("--nope"))
    }
}

final class ArcadeSetTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws { directory = try scratchFolder() }

    func testOptions() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/roms/hotd.zip", "--set", "hotd", "--set-folder", "/a", "--set-folder", "/b c", "--coins", "2"],
            support: directory
        )
        XCTAssertEqual(options.arcadeSet?.name, "hotd")
        XCTAssertEqual(options.arcadeSet?.folders.map(\.path), ["/a", "/b c"])
        XCTAssertEqual(options.coins, 2)
        XCTAssertThrowsError(try PlayerOptions(arguments: ["--core", "/c", "--game", "/g", "--coins", "x"], support: directory))
    }

    private func write(_ set: ArcadeSet, game name: String, hidesCrosshairs: Bool = false) throws -> URL {
        let folder = directory.appendingPathComponent("launch", isDirectory: true)
        try RealDisk.files.createDirectory(at: folder, withIntermediateDirectories: true)
        let game = directory.appendingPathComponent(name, isDirectory: false)
        try RealDisk.files.writeData(Data(), to: game, options: [])
        return try ArcadeLaunchFiles(disk: RealDisk.files).write(
            starting: set, of: game, saves: directory.appendingPathComponent("Saves", isDirectory: true),
            hidesCrosshairs: hidesCrosshairs, to: folder
        )
    }

    private func text(_ file: URL) throws -> String { String(decoding: try RealDisk.files.readData(from: file), as: UTF8.self) }

    func testTheCommandStartsTheSetAndNothingIsWrittenBesideIt() throws {
        let command = try write(ArcadeSet(name: "hotd", folders: [URL(fileURLWithPath: "/shared sets", isDirectory: true)]), game: "hotd.zip")
        let folder = command.deletingLastPathComponent()
        XCTAssertEqual(try text(command), "hotd -inipath \"\(folder.path)\"")
        let settings = try text(folder.appendingPathComponent("mame.ini"))
        XCTAssertTrue(settings.contains("rompath \"\(folder.path);\(directory.path);/shared sets\""), settings)
        for line in settings.split(separator: "\n") where line.contains("_directory") {
            XCTAssertTrue(line.contains(directory.appendingPathComponent("Saves").path), String(line))
        }
        XCTAssertFalse(RealDisk.files.fileExists(atPath: folder.appendingPathComponent("cross1.png").path))
    }

    func testRenamedDownloadsAreFoundAndCrosshairsBlanked() throws {
        let folder = try write(ArcadeSet(name: "hotd"), game: "hotd(1).zip", hidesCrosshairs: true).deletingLastPathComponent()
        for name in ["hotd.zip", "cross1.png", "cross8.png"] {
            XCTAssertTrue(RealDisk.files.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }
    }

    func testOnlySetNamesReachTheCommand() {
        for name in ["", "a b", "hotd -rompath", "x\"y", "../a"] {
            XCTAssertThrowsError(try write(ArcadeSet(name: name), game: "a.zip"), name)
        }
    }

    func testCoinsGoInOneAfterTheOtherOnceTheBoardIsUp() {
        var inserter = CoinInserter(coins: 2)
        var presses = 0
        var wasPressed = false
        var first: Int?
        for frame in 0 ..< 60 * 20 {
            let isPressed = inserter.isPressed(after: 1.0 / 60)
            if isPressed, !wasPressed {
                presses += 1
                first = first ?? frame
            }
            wasPressed = isPressed
        }
        XCTAssertEqual(presses, 2)
        XCTAssertGreaterThanOrEqual(first ?? 0, 590)
    }

    func testCoinsWaitForABoardThatStartsSlowly() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--coins", "1", "--coin-delay", "22"], support: directory
        )
        var inserter = CoinInserter(coins: options.coins, bootDelay: options.coinDelay)
        let first = (0 ..< 60 * 30).first { _ in inserter.isPressed(after: 1.0 / 60) }
        XCTAssertGreaterThanOrEqual(first ?? 0, 60 * 22 - 2)
    }

    func testCoinsShotInOneByOneLaterAreAllCounted() {
        var inserter = CoinInserter(coins: 0)
        var presses = 0
        var wasPressed = false
        for frame in 0 ..< 60 * 40 {
            if frame == 60 * 30 { (0 ..< 4).forEach { _ in inserter.insert() } }
            let isPressed = inserter.isPressed(after: 1.0 / 60)
            if isPressed, !wasPressed { presses += 1 }
            XCTAssertFalse(isPressed && frame < 60 * 30)
            wasPressed = isPressed
        }
        XCTAssertEqual(presses, 4)
    }

    func testCoresAnswerQuestions() throws {
        XCTAssertNil(try CoreQuestion(arguments: ["--core", "/c", "--game", "/g"]))
        XCTAssertThrowsError(try CoreQuestion(arguments: ["--core", "/c", "--ask", "weather"]))
        let core = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("libFakeLibretroCore.dylib")
        let question = try XCTUnwrap(CoreQuestion(arguments: ["--core", core.path, "--ask", "version"]))
        var answer = ""
        try question.answer(disk: RealDisk.files, unpacker: GameArchiveUnpackerImpl()) { answer += $0 }
        XCTAssertEqual(answer, "1")
    }
}

final class FramePacerTests: XCTestCase {
    private func counts(fps: Double, hertz: Double, refreshes: Int) -> (frames: [Int], speed: Double) {
        var pacer = FramePacer(framesPerSecond: fps)
        let frames = (0 ..< refreshes).map {
            pacer.framesToRun(at: Double($0) / hertz, refreshInterval: 1 / hertz)
        }
        return (frames, pacer.speed)
    }

    func testNearbyRatesRunInLockstep() {
        let nes = counts(fps: 60.0988, hertz: 60, refreshes: 6000)
        XCTAssertTrue(nes.frames.allSatisfy { $0 == 1 })
        XCTAssertEqual(nes.speed, 60 / 60.0988, accuracy: 1e-6)

        let fast = counts(fps: 60.0988, hertz: 120, refreshes: 8).frames
        XCTAssertEqual(fast, [0, 1, 0, 1, 0, 1, 0, 1])
    }

    func testOtherRatesKeepTheirSpeed() {
        let pal = counts(fps: 50, hertz: 60, refreshes: 600)
        XCTAssertEqual(pal.frames.reduce(0, +), 500)
        XCTAssertEqual(pal.speed, 1)
    }

    func testMissedRefreshIsMadeUpButALongFreezeIsNot() {
        var pacer = FramePacer(framesPerSecond: 60)
        XCTAssertEqual(pacer.framesToRun(at: 0, refreshInterval: 1 / 60), 1)
        XCTAssertEqual(pacer.framesToRun(at: 2 / 60, refreshInterval: 1 / 60), 2)
        XCTAssertEqual(pacer.framesToRun(at: 600, refreshInterval: 1 / 60), 4)
        XCTAssertEqual(pacer.framesToRun(at: 600 + 1 / 60, refreshInterval: 1 / 60), 1)
    }
}

final class AudioPipelineTests: XCTestCase {
    /// Runs `seconds` of game against a device of a slightly different speed
    /// and returns the lowest and highest fill after the first second.
    private func fillRange(coreSpeed: Double, seconds: Int) -> (low: Int, high: Int) {
        let pipeline = AudioPipeline(outputRate: 48_000)
        let samples = [Int16](repeating: 1000, count: 735 * 2)
        var left = [Float](repeating: 0, count: 800)
        var right = left
        var low = Int.max
        var high = 0
        for frame in 0 ..< seconds * 60 {
            // The core claims 44.1 kHz but delivers it `coreSpeed` times as fast.
            pipeline.write(samples, inputRate: 44_100 / coreSpeed)
            pipeline.read(left: &left, right: &right, frames: 800)
            guard frame >= 60 else { continue }
            low = min(low, pipeline.bufferedFrames)
            high = max(high, pipeline.bufferedFrames)
        }
        return (low, high)
    }

    func testBufferNeitherDrainsNorOverflowsWhenClocksDrift() {
        for speed in [0.997, 1, 1.003] {
            let range = fillRange(coreSpeed: speed, seconds: 120)
            XCTAssertGreaterThan(range.low, 400, "speed \(speed)")
            XCTAssertLessThan(range.high, 6400, "speed \(speed)")
        }
    }

    func testSamplesArriveInOrderAndUnderrunsAreSilent() {
        let pipeline = AudioPipeline(outputRate: 48_000)
        pipeline.write((0 ..< 100).flatMap { [Int16($0 * 100), Int16(-$0 * 100)] }, inputRate: 48_000)
        var left = [Float](repeating: 9, count: 4000)
        var right = left
        pipeline.read(left: &left, right: &right, frames: 4000)
        let sound = left[2400 ..< 2490]
        XCTAssertEqual(Array(sound), sound.sorted())
        XCTAssertGreaterThan(sound.last ?? 0, 0.2)
        XCTAssertEqual(right[2480], -left[2480])
        XCTAssertEqual(left.last, 0)
    }
}

final class VideoFrameTests: XCTestCase {
    func testNarrowFormatsExpandToFullRange() {
        XCTAssertEqual(CorePixelFormat.rgb565.opaque(0xFFFF), 0xFFFF_FFFF)
        XCTAssertEqual(CorePixelFormat.rgb565.opaque(0xF800), 0xFFFF_0000)
        XCTAssertEqual(CorePixelFormat.rgb565.opaque(0x07E0), 0xFF00_FF00)
        XCTAssertEqual(CorePixelFormat.xrgb1555.opaque(0x7FFF), 0xFFFF_FFFF)
        XCTAssertEqual(CorePixelFormat.xrgb1555.opaque(0x03E0), 0xFF00_FF00)
        XCTAssertEqual(CorePixelFormat.xrgb1555.opaque(0x001F), 0xFF00_00FF)
    }
}

private extension GunState {
    func isAtSlot(_ slots: [PicturePlacement]) -> Bool { slots.contains { $0.contains(self) } }
}

final class GunStateTests: XCTestCase {
    private func value(_ gun: GunState, _ id: Int32) -> Int16 { gun.value(forID: UInt32(id)) }

    func testReadsTheVirtualStickReport() throws {
        // x = 4095, y = 0; trigger, magazine and front barrel; d-pad right.
        let gun = try XCTUnwrap(GunState(stickReport: [1, 0xFF, 0x0F, 0, 0, 9, 9, 9, 9, 0b0000_1101, 0b0100] as [UInt8]))
        XCTAssertEqual(gun.x, 1)
        XCTAssertEqual(gun.y, -1)
        XCTAssertTrue(gun.trigger && gun.offscreenShot && gun.start)
        XCTAssertFalse(gun.auxiliaryA || gun.auxiliaryB)
        XCTAssertEqual(gun.pad, JoypadState([.right]))
        XCTAssertNil(GunState(stickReport: [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] as [UInt8]))
        XCTAssertNil(GunState(stickReport: [1, 0, 0] as [UInt8]))
    }

    func testReboundButtonsGiveUpWhatTheyDid() throws {
        let layout = GunButtonLayout.standard.replacing([.trigger: [0, 8], .offscreen: [], .b: [3]])
        func gun(_ low: UInt8, _ high: UInt8 = 0) throws -> GunState {
            try XCTUnwrap(GunState(stickReport: [1, 0, 0, 0, 0, 0, 0, 0, 0, low, high] as [UInt8], layout: layout))
        }
        XCTAssertTrue(try gun(1).trigger)
        let up = try gun(0, 1)
        XCTAssertTrue(up.trigger)
        XCTAssertEqual(up.pad, JoypadState([]))
        XCTAssertFalse(try gun(0b100).offscreenShot)
        let front = try gun(0b1000)
        XCTAssertTrue(front.auxiliaryB)
        XCTAssertFalse(front.start)
        XCTAssertTrue(try gun(0b10).auxiliaryA, "nobody changed it")
    }

    func testGunButtonArguments() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--gun-button", "2:start=3,4", "--gun-button", "2:offscreen="],
            support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(options.gunLayouts, [2: GunButtonLayout.standard.replacing([.start: [3, 4], .offscreen: []])])
        for bad in ["2:start", "start=1", "2:jump=1", "2:start=x"] {
            XCTAssertThrowsError(try PlayerOptions(
                arguments: ["--core", "/c", "--game", "/g", "--gun-button", bad], support: URL(fileURLWithPath: "/s")
            ), bad)
        }
    }

    func testAimFollowsThePictureInsideItsBlackBars() {
        // 4:3 on a 16:9 screen covers three quarters of its width.
        let extent = PictureFit.extent(aspectRatio: 4.0 / 3, width: 1920, height: 1080)
        XCTAssertEqual(extent, SIMD2(0.75, 1))
        let picture = WholeViewFramingImpl().placement(aspectRatio: 4.0 / 3, in: CGSize(width: 1920, height: 1080))
        let edge = GunState(x: 0.75, y: 0.5).aimed(at: picture)
        XCTAssertEqual(value(edge, RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X), 32767)
        XCTAssertEqual(value(edge, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN), 0)
        let bar = GunState(x: 0.8, y: 0).aimed(at: picture)
        XCTAssertEqual(value(bar, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN), 1)
    }

    func testZapperSwitchClosesBrieflyHoweverLongThePull() {
        for pull in [\GunState.trigger, \GunState.offscreenShot] {
            var zapper = ZapperTrigger()
            var held = GunState()
            held[keyPath: pull] = true
            let closed = { (gun: GunState) in
                self.value(zapper.apply(to: gun), RETRO_DEVICE_ID_LIGHTGUN_TRIGGER) == 1
            }
            XCTAssertEqual((0 ..< 5).map { _ in closed(held) }, [true, true, true, false, false])
            XCTAssertFalse(closed(GunState()))
            XCTAssertTrue(closed(held))
        }
    }

    func testShotsAtTheCabinetPressTheScreenSwitch() throws {
        let cabinet = try XCTUnwrap(CabinetArts.art(named: "upright")?.framing(for: .sole, coinSlots: 2))
        let view = CGSize(width: 1920, height: 1080)
        let picture = cabinet.placement(aspectRatio: 4.0 / 3, in: view)
        let slots = cabinet.coinSlots(aspectRatio: 4.0 / 3, in: view).map(\.target)
        var coins = CoinSlots(coins: 0, bootDelay: 0)
        func pressed(x: Double, y: Double, _ pull: WritableKeyPath<GunState, Bool>? = \.trigger) -> Bool {
            var gun = GunState(x: x, y: y)
            if let pull { gun[keyPath: pull] = true }
            var aims = [gun]
            coins.take(&aims, at: slots)
            var input = ControllerInput(guns: aims.map { $0.aimed(at: picture) }, pads: [JoypadState()], analogs: [])
            var adapter = GunKind.screenSwitch.makeAdapter()
            adapter.adapt(&input)
            XCTAssertEqual(value(input.guns[0], RETRO_DEVICE_ID_LIGHTGUN_TRIGGER) == 1, pull != nil && !aims[0].isAtSlot(slots))
            return value(input.guns[0], RETRO_DEVICE_ID_LIGHTGUN_AUX_A) == 1
        }
        let beside = picture.center.x + picture.extent.x + 0.03
        let above = picture.center.y - picture.extent.y - 0.03
        XCTAssertTrue(pressed(x: beside, y: 0), "at the frame's side")
        XCTAssertTrue(pressed(x: -beside, y: 0))
        XCTAssertTrue(pressed(x: 0, y: above), "at the marquee")
        XCTAssertFalse(pressed(x: 0, y: 0), "in the game")
        XCTAssertTrue(pressed(x: 0, y: 0, \.offscreenShot), "the magazine button works wherever the gun points")
        XCTAssertFalse(pressed(x: beside, y: 0, nil), "aiming alone is no shot")
        let slot = try XCTUnwrap(slots.first)
        XCTAssertFalse(pressed(x: slot.center.x, y: slot.center.y), "that is a coin")
    }

    func testMagazineShootsOffScreenOnEveryCore() {
        var gun = GunState()
        gun.offscreenShot = true
        for id in [RETRO_DEVICE_ID_LIGHTGUN_TRIGGER, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN, RETRO_DEVICE_ID_LIGHTGUN_RELOAD] {
            XCTAssertEqual(value(gun, id), 1)
        }
    }
}

final class AnalogStateTests: XCTestCase {
    func testAnswersInLibretrosTerms() {
        var state = AnalogState()
        state.left = SIMD2(1, 0.5)
        state.right = SIMD2(-2, 0)
        state.rightTrigger = 1
        XCTAssertEqual(state.value(index: 0, id: 0), 32767)
        XCTAssertEqual(state.value(index: 0, id: 1), -16384, "up is negative")
        XCTAssertEqual(state.value(index: 1, id: 0), -32767)
        XCTAssertEqual(state.value(index: 2, id: 13), 32767)
        XCTAssertEqual(state.value(index: 2, id: 12), 0)
    }

    func testArrowKeysPushTheStick() {
        var pad = PlayerInput()
        pad.analog.left = SIMD2(0.3, 0.3)
        let both = pad.union(PlayerInputLayout.standardKeys.input(from: KeysAndMouse(keys: [123])))
        XCTAssertEqual(both.analog.left, SIMD2(-1, 0.3))
        XCTAssertEqual(both.buttons, JoypadState([.left]))
    }
}

final class PlayerInputTests: XCTestCase {
    func testLayoutsSurviveTheCommandLine() throws {
        let keys = PlayerInputLayout(player: 1, device: .keyboard, sources: [0: [49, 6], 16: [2], 8: []])
        let pad = PlayerInputLayout(player: 2, device: .gamepad(kind: "dualSense"), sources: [0: [8]])
        XCTAssertEqual(keys.arguments, ["--input", "1:keyboard:0=6,49;16=2"])
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g"] + keys.arguments + pad.arguments, support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(options.inputLayouts, [keys, pad])
        for bad in ["", "1:keyboard", "0:keyboard:", "1:mouse:0=1", "1:keyboard:99=1", "1:keyboard:0=a"] {
            XCTAssertNil(PlayerInputLayout(bad), bad)
        }
    }

    func testAPadsControlsWorkWhatTheyWereGiven() {
        let layout = PlayerInputLayout(player: 1, device: .gamepad(kind: "standard"), sources: [0: [8], 4: [19], 12: [12], 16: [7]])
        var pad = PlayerInput(buttons: JoypadState([.a, .b, .right]))
        pad.analog.left = SIMD2(0, 0.8)
        pad.analog.leftTrigger = 0.25
        let input = layout.input(from: pad)
        XCTAssertEqual(input.buttons, JoypadState([.b, .up]))
        XCTAssertEqual(input.analog.left, SIMD2(1, 0))
        XCTAssertEqual(input.analog.leftTrigger, 0.25)
        XCTAssertTrue(layout.usesLeftStickAsSource)
    }

    func testTheMousePlaysBesideTheKeys() {
        let button = MouseSource.button(1).number, right = MouseSource.right.number, up = MouseSource.up.number
        let layout = PlayerInputLayout(player: 1, device: .keyboard, sources: [0: [6, button], 20: [right], 23: [up], 7: [right]])
        XCTAssertTrue(layout.usesMouseMotion)
        XCTAssertFalse(PlayerInputLayout.standardKeys.usesMouseMotion)
        XCTAssertEqual(PlayerInputLayout(layout.arguments[1]), layout)

        var held = KeysAndMouse(mouseButtons: [1])
        held.motion.move(x: 400, y: -4)
        held.motion.nextFrame()
        let input = layout.input(from: held)
        XCTAssertEqual(input.buttons, JoypadState([.b, .right]))
        XCTAssertGreaterThan(input.analog.right.x, 0.5, "past the dead zone")
        XCTAssertEqual(input.analog.right.y / input.analog.right.x, 0.25, accuracy: 1e-5, "the way the mouse went")
        for _ in 0 ..< 10 { held.motion.nextFrame() }
        XCTAssertEqual(layout.input(from: held).analog.right, SIMD2(0, 0), "stops with the mouse")
        XCTAssertEqual(layout.input(from: held.withoutMouse), PlayerInput(), "a light gun's mouse presses nothing")
    }

    func testMouseNumbersAreNotKeys() {
        for source in [MouseSource.button(0), .button(7), .left, .right, .up, .down] {
            XCTAssertEqual(MouseSource(number: source.number), source)
            XCTAssertGreaterThan(source.number, 255)
        }
        XCTAssertNil(MouseSource(number: 126))
    }

    func testPadsGoToThePlayersWhoChoseThem() {
        XCTAssertEqual(PadSeating.players(ofPads: ["a", "b"], choices: [:]), [0, 1])
        XCTAssertEqual(PadSeating.players(ofPads: ["a", "b"], choices: [0: "b"]), [1, 0])
        XCTAssertEqual(PadSeating.players(ofPads: ["a"], choices: [1: "a"]), [1])
        XCTAssertEqual(PadSeating.players(ofPads: ["a", "a"], choices: [0: "a", 1: "a"]), [0, 1])
        XCTAssertEqual(PadSeating.players(ofPads: ["a"], choices: [0: "b"]), [0], "theirs is away")
    }

    func testModifierKeysAreToldApart() {
        let shift: UInt = 1 << 17
        var held: Set<Int> = []
        ModifierKey(keyCode: 56)?.update(&held, flags: shift)
        ModifierKey(keyCode: 60)?.update(&held, flags: shift)
        XCTAssertEqual(held, [56, 60])
        ModifierKey(keyCode: 56)?.update(&held, flags: shift)
        XCTAssertEqual(held, [60], "the other one is still down")
        XCTAssertNil(ModifierKey(keyCode: 57))
    }
}

final class TouchStateTests: XCTestCase {
    /// Black bars left and right.
    private let picture = PicturePlacement(extent: SIMD2(0.5, 1))

    private func assertTouch(
        _ touch: TouchState, at x: Double, _ y: Double, _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(touch.isPressed, message, file: file, line: line)
        XCTAssertEqual(touch.x, x, accuracy: 0.002, message, file: file, line: line)
        XCTAssertEqual(touch.y, y, accuracy: 0.002, message, file: file, line: line)
    }

    func testTheCoreIsToldWhereItsPictureIsTouched() {
        let touch = TouchState(x: 0.5, y: -1, isPressed: true)
        XCTAssertEqual((0 ... 3).map { touch.value(forID: $0) }, [16384, -32767, 1, 1])
        XCTAssertEqual((0 ... 3).map { TouchState().value(forID: $0) }, [0, 0, 0, 0])
    }

    func testATouchOnThePictureIsFeltAndOneBesideItIsNot() {
        var touches = TouchTracker()
        touches.take(ScreenPoint(x: 0.25, y: -0.5))
        assertTouch(touches.nextFrame(.whole, at: picture), at: 0.5, -0.5)
        var beside = TouchTracker()
        beside.take(ScreenPoint(x: 0.8, y: 0))
        XCTAssertEqual(beside.nextFrame(.whole, at: picture), TouchState())
        beside.take(ScreenPoint(x: 0, y: 0))
        XCTAssertEqual(beside.nextFrame(.whole, at: picture), TouchState(), "it did not begin there")
    }

    func testAShortTapLastsLongEnoughForTheGame() {
        var touches = TouchTracker()
        touches.take(ScreenPoint(x: 0, y: 0.5))
        touches.take(nil)
        for frame in 1 ... TouchTracker.shortestTouch {
            assertTouch(touches.nextFrame(.whole, at: picture), at: 0, 0.5, "frame \(frame)")
        }
        XCTAssertEqual(touches.nextFrame(.whole, at: picture), TouchState())
    }

    func testTwoQuickTapsAreNotOne() {
        var touches = TouchTracker()
        touches.take(ScreenPoint(x: 0, y: 0))
        XCTAssertTrue(touches.nextFrame(.whole, at: picture).isPressed)
        touches.take(nil)
        touches.take(ScreenPoint(x: 0.25, y: 0))
        XCTAssertFalse(touches.nextFrame(.whole, at: picture).isPressed)
        assertTouch(touches.nextFrame(.whole, at: picture), at: 0.5, 0)
    }

    func testTheTouchScreenIsFoundWhereItIsShown() {
        let full = PicturePlacement(extent: SIMD2(1, 1))
        func touch(_ screens: ConsoleScreens, _ x: Double, _ y: Double) -> TouchState {
            var touches = TouchTracker()
            touches.take(ScreenPoint(x: x, y: y))
            return touches.nextFrame(ScreenControl.doubleScreen.arrangement(for: screens), at: full)
        }
        // The middle of the lower half of the core's picture, every time.
        assertTouch(touch(.stacked, 0, 0.5), at: 0, 0.5)
        assertTouch(touch(.sideBySide, 0.5, 0), at: 0, 0.5)
        assertTouch(touch(.touch, 0, 0), at: 0, 0.5)
        XCTAssertFalse(touch(.stacked, 0, -0.5).isPressed, "the upper screen feels nothing")
        XCTAssertFalse(touch(.sideBySide, -0.5, 0).isPressed)
        XCTAssertFalse(touch(.top, 0, 0).isPressed)
        XCTAssertFalse(touch(.apart, 0, 0).isPressed, "the TV shows only the upper one")
    }

    func testALineDrawnOffTheTouchScreenEndsAtItsEdge() {
        let full = PicturePlacement(extent: SIMD2(1, 1))
        var touches = TouchTracker()
        touches.take(ScreenPoint(x: 0, y: 0.5))
        _ = touches.nextFrame(.stacked, at: full)
        touches.take(ScreenPoint(x: 0.5, y: -0.5))
        assertTouch(touches.nextFrame(.stacked, at: full), at: 0.5, 0)
        XCTAssertGreaterThan(touches.nextFrame(.stacked, at: full).y, 0, "still on the lower screen")
    }

    func testTheWindowShowsTheTouchScreenOnlyWhileTheTVShowsTheOther() {
        let screens = ScreenControl.doubleScreen
        XCTAssertEqual(screens.windowArrangement(for: .apart), .lowerOnly)
        XCTAssertEqual(screens.arrangement(for: .apart), .upperOnly)
        XCTAssertNil(screens.windowArrangement(for: .sideBySide))
        XCTAssertNil(ScreenControl.cemu.windowArrangement(for: .both))
    }

    func testScreensCanBeApartOnlyWithATV() {
        let screens = ScreenControl.doubleScreen
        XCTAssertFalse(screens.choice(kept: nil, onTV: false).canBeApart)
        XCTAssertTrue(screens.choice(kept: nil, onTV: true).canBeApart)
        XCTAssertEqual(screens.choice(kept: .apart, onTV: true).screens, .apart)
        XCTAssertEqual(screens.choice(kept: .apart, onTV: false).screens, .stacked)
        XCTAssertEqual(screens.choice(kept: nil, onTV: true).screens, .sideBySide)
        XCTAssertEqual(ScreenControl.cemu.choice(kept: nil, onTV: true), ScreensChoice(screens: .tv, offered: [.tv, .gamePad, .both]))
    }

    func testScreensKeepTheirShape() {
        // 256 by 384 pixels, as the core draws both.
        let picture = 256.0 / 384
        for (screens, aspect) in [(ConsoleScreens.stacked, picture), (.sideBySide, 512.0 / 192), (.top, 256.0 / 192), (.touch, 256.0 / 192)] {
            XCTAssertEqual(picture * ScreenControl.doubleScreen.arrangement(for: screens).shape, aspect, accuracy: 1e-9)
        }
    }

    func testTheCoreHearsWhichScreensToShow() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g.wua", "--screen-control", "cemu"], support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(
            options.screenControl?.coreOptions(for: .gamePad), ["cemu_screen": "gamepad", "cemu_sound": "gamepad"]
        )
        XCTAssertThrowsError(try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g.wua", "--screen-control", "ds"], support: URL(fileURLWithPath: "/s")
        ))
    }
}

final class WiiRemotePointerTests: XCTestCase {
    func testAimStaysInsideTheRangeThatReachesTheScreen() {
        var gun = GunState()
        gun.x = 1
        gun.y = -0.5
        let full = Double(Int16.max) * WiiRemotePointer.screenShare
        XCTAssertEqual(Double(gun.pointerValue(forID: 0)), full, accuracy: 1)
        XCTAssertEqual(Double(gun.pointerValue(forID: 1)), -full / 2, accuracy: 1)
        XCTAssertEqual(gun.pointerValue(forID: 2), 1)
        gun.offscreenShot = true
        XCTAssertEqual(gun.pointerValue(forID: 0), .max, "out of the sensor bar's sight")
        XCTAssertEqual(gun.pointerValue(forID: 2), 0)
    }

    func testButtonsJoinThePlayersPad() {
        var gun = GunState()
        gun.trigger = true
        gun.start = true
        gun.pad[.select] = true
        var pads = [JoypadState([.up])]
        WiiRemotePointer.press([gun, GunState()], on: &pads)
        XCTAssertEqual(pads, [JoypadState([.up, .b, .start, .select]), JoypadState()])
    }

    func testOptions() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g/PS3_DISC.SFB", "--title", "Wet", "--guns", "--wii-remotes"],
            support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(options.gunKind, .wiiRemote)
        XCTAssertEqual(options.title, "Wet")
    }
}

final class CoreExchangeTests: XCTestCase {
    /// Dolphin delivers sound and reads the pads on threads of its own.
    func testSoundFromAnotherThreadIsHandedOverOnce() async {
        let exchange = CoreExchange()
        await Task.detached {
            [Int16](1...4).withUnsafeBufferPointer { exchange.append($0) }
        }.value
        XCTAssertEqual(exchange.takeSound(), [1, 2, 3, 4])
        XCTAssertEqual(exchange.takeSound(), [])
    }

    func testUnheardSoundIsDroppedOldestFirst() {
        let exchange = CoreExchange()
        [Int16](repeating: 1, count: 48_000).withUnsafeBufferPointer { exchange.append($0) }
        [Int16](repeating: 2, count: 10).withUnsafeBufferPointer { exchange.append($0) }
        let sound = exchange.takeSound()
        XCTAssertEqual(sound.count, 48_000)
        XCTAssertEqual(sound.suffix(11), [1] + [Int16](repeating: 2, count: 10))
    }
}

final class MovePadTests: XCTestCase {
    /// What RPCS3's libretro core makes of a stick: `ConvertToSquirclePoint`.
    private func aim(of stick: SIMD2<Float>) -> SIMD2<Float> {
        let angle = atan2(-stick.y, stick.x)
        let length = (1 + pow(sin(2 * angle), 2) / 4) * min(hypot(stick.x, stick.y), 1)
        return SIMD2(length * cos(angle), length * sin(angle))
    }

    func testTheCoreSeesTheAimUnbent() {
        for (x, y) in [(0.0, 0.0), (0.5, 0.5), (-0.8, 0.8), (0.9, -0.3), (0, 0.95), (-0.4, -0.7)] {
            let seen = aim(of: MovePad.stick(of: GunState(x: x, y: y)))
            XCTAssertEqual(Double(seen.x), x, accuracy: 0.001, "\(x), \(y)")
            XCTAssertEqual(Double(seen.y), y, accuracy: 0.001, "\(x), \(y)")
        }
    }

    func testOnlyAimOffThePictureTiltsTheStickFully() {
        var reloading = GunState()
        reloading.offscreenShot = true
        XCTAssertEqual(MovePad.stick(of: reloading), SIMD2(-1, 0))
        XCTAssertEqual(MovePad.stick(of: GunState(x: 0.2, y: 1.1)), SIMD2(-1, 0))
        XCTAssertGreaterThan(MovePad.stick(of: GunState(x: -1, y: 0)).x, -1)
    }

    func testGunsTakeTheLastPads() {
        var first = GunState()
        first.trigger = true
        first.pad[.select] = true
        var second = GunState()
        second.offscreenShot = true
        var pads = [JoypadState()]
        pads[0][.b] = true
        var analogs = [AnalogState()]
        MovePad.press([first, second], on: &pads, analogs: &analogs)
        XCTAssertEqual(pads.count, 7)
        XCTAssertEqual(analogs.count, 7)
        XCTAssertTrue(pads[0][.b])
        XCTAssertTrue(pads[6][.r2])
        XCTAssertTrue(pads[6][.select])
        XCTAssertTrue(pads[5][.r2])
        XCTAssertEqual(analogs[5].left.x, -1)
    }

    func testTheFlagIsRead() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--guns", "--moves"], support: URL(fileURLWithPath: "/s")
        )
        XCTAssertEqual(options.gunKind, .move)
    }
}

final class GunCon2TriggerTests: XCTestCase {
    private func pulled(x: Double = 0, y: Double = 0) -> GunState {
        var gun = GunState(x: x, y: y)
        gun.trigger = true
        return gun
    }

    func testAShotAtTheMiddleCalibratesOnceAMomentLater() {
        var trigger = GunCon2Trigger(player: 0)
        var gun = pulled(x: 0.1, y: -0.1)
        let once = [false, false, false, false, true, true, false, false]
        XCTAssertEqual(once.map { _ in trigger.calibrates(&gun) }, once)
        gun.trigger = false
        XCTAssertFalse(trigger.calibrates(&gun))
        gun.trigger = true
        XCTAssertEqual(once.map { _ in trigger.calibrates(&gun) }, once)
    }

    func testAShortPullIsHeldUntilItHasCalibrated() {
        var trigger = GunCon2Trigger(player: 0)
        var gun = pulled()
        _ = trigger.calibrates(&gun)
        let held = (0 ..< 6).map { _ in
            var released = GunState()
            _ = trigger.calibrates(&released)
            return released.trigger
        }
        XCTAssertEqual(held, [true, true, true, true, true, false])
    }

    func testNoTwoGunsCalibrateEquallyLate() {
        let delays = (0 ..< 2).map { player in
            var trigger = GunCon2Trigger(player: player)
            var gun = pulled()
            return (0 ..< 20).first { _ in trigger.calibrates(&gun) }
        }
        XCTAssertEqual(delays, [4, 8])
    }

    func testShotsElsewhereAreLeftAlone() {
        var trigger = GunCon2Trigger(player: 0)
        var gun = pulled(x: 0.5)
        XCTAssertFalse((0 ..< 10).contains { _ in trigger.calibrates(&gun) })
        // Dragging a held trigger over the middle is no shot at it.
        gun.x = 0
        XCTAssertFalse((0 ..< 10).contains { _ in trigger.calibrates(&gun) })
    }

    func testOffscreenShotsLeaveTheTriggerAlone() {
        var gun = GunState()
        gun.offscreenShot = true
        gun.hasOffscreenButton = true
        XCTAssertEqual(gun.value(forID: UInt32(RETRO_DEVICE_ID_LIGHTGUN_TRIGGER)), 0)
        XCTAssertEqual(gun.value(forID: UInt32(RETRO_DEVICE_ID_LIGHTGUN_RELOAD)), 1)
    }
}

final class PictureFilterTests: XCTestCase {
    func testTelevisionLinesDoNotGrowWithTheResolution() {
        let lines = [144, 224, 240, 448, 480, 512, 1344, 1536, 1584, 0].map(PictureFilter.televisionLines)
        XCTAssertEqual(lines, [144, 224, 240, 224, 240, 256, 224, 256, 226, 1])
    }

    func testGunsNeedAFlatPicture() {
        XCTAssertEqual(PictureFilter.curvedCRT.drawn(withGuns: true), .crt)
        XCTAssertEqual(PictureFilter.curvedCRT.drawn(withGuns: false), .curvedCRT)
    }

    func testOnlyCurvedGlassIsKeptFromGuns() {
        let flat = PictureFilter.allCases.filter { $0 != .curvedCRT }
        XCTAssertEqual(flat.map { $0.drawn(withGuns: true) }, flat)
    }

    func testOldFiltersKeepTheirShortcuts() {
        XCTAssertEqual(PictureFilter.allCases.prefix(6), [.pixels, .smooth, .scanlines, .crt, .curvedCRT, .lcd])
    }
}

final class SaveStateStoreTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private var directory: URL!
    private var store: SaveStateStore!

    override func setUp() {
        directory = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = SaveStateStore(files: PlayerStateFiles(directory: directory, game: URL(fileURLWithPath: "/g/Game (U).iso")), disk: fs)
    }

    override func tearDown() { try? fs.removeItem(at: directory) }

    func testKeepsStatesNewestFirstUntilDeleted() throws {
        let old = try store.add(KeptState(machine: Data([1])), picture: Data([9]), date: Date(timeIntervalSince1970: 1000))
        let new = try store.add(KeptState(machine: Data([2])), picture: nil, date: Date(timeIntervalSince1970: 2000.5))
        XCTAssertEqual(store.all().map(\.date), [new.date, old.date])
        XCTAssertEqual(try store.read(store.all()[0].file).machine, Data([2]))
        XCTAssertEqual(try fs.readData(from: old.picture), Data([9]))

        try store.delete(old)
        XCTAssertEqual(store.all().map(\.date), [new.date])
        XCTAssertFalse(fs.fileExists(atPath: old.picture.path))
    }

    func testEmptySpaceTakesNoRoomAndOldFilesStillLoad() throws {
        let state = Data([1, 2, 3]) + Data(count: 5_000_000)
        try store.write(KeptState(machine: state), to: store.files.quick)
        XCTAssertLessThan(try fs.readData(from: store.files.quick).count, 100_000)
        XCTAssertEqual(try store.read(store.files.quick), KeptState(machine: state))
        try fs.writeData(state, to: store.files.quick, options: [])
        XCTAssertEqual(try store.read(store.files.quick), KeptState(machine: state))
    }

    func testAStateKeepsTheTimer() throws {
        let kept = KeptState(machine: Data([1, 2, 3]), timer: RunTimer(seconds: 3723.456, isRunning: true), disc: 2)
        try store.write(kept, to: store.files.quick)
        XCTAssertEqual(try store.read(store.files.quick), kept)
        try fs.writeData(fs.readData(from: store.files.quick).prefix(12), to: store.files.quick, options: [])
        XCTAssertThrowsError(try store.read(store.files.quick), "cut short")
    }
}

@MainActor
final class RunTimerTests: XCTestCase {
    private let fs = FakeFS()
    private let file = URL(fileURLWithPath: "/st/Game.timer")

    private func makeClock() -> RunClock {
        RunClock(stores: [.disc(1): RunTimerStoreImpl(file: file, disk: fs)], place: .disc(1)) { XCTFail("\($0)") }
    }

    func testOnlyARunningTimerCounts() {
        let clock = makeClock()
        clock.advance(by: 1)
        XCTAssertEqual(clock.timer, RunTimer())
        clock.run(true)
        for _ in 0 ..< 90 { clock.advance(by: 1 / 60) }
        clock.run(false)
        clock.advance(by: 1)
        XCTAssertEqual(clock.timer.text, "0:01.50 (1)")
        clock.run(true)
        clock.reset()
        XCTAssertTrue(clock.timer.isAtZero)
    }

    func testEveryStartCountsAlsoAfterAResetAndALoadedState() {
        let clock = makeClock()
        clock.run(true)
        clock.run(true)
        XCTAssertEqual(clock.timer.starts, 1, "it ran already")
        clock.advance(by: 1)
        let state = clock.timer
        clock.run(false)
        clock.run(true)
        clock.reset()
        XCTAssertEqual(clock.timer.text, "0:00.00 (2)")
        clock.run(true)
        clock.restore(state)
        XCTAssertEqual(clock.timer, RunTimer(seconds: 1, isRunning: true, starts: 3))
        clock.finish()
        XCTAssertEqual(makeClock().timer.starts, 3, "going on the next time is no start")
    }

    func testATimerFromBeforeStartsWereCountedIsKept() throws {
        try fs.writeData(Data(#"{"seconds":3,"isRunning":false}"#.utf8), to: file, options: [])
        XCTAssertEqual(makeClock().timer, RunTimer(seconds: 3, starts: 1))
        try fs.writeData(Data(#"{"seconds":0,"isRunning":false}"#.utf8), to: file, options: [])
        XCTAssertEqual(makeClock().timer, RunTimer())
    }

    func testTheTimerGoesOnTheNextTimeTheGameIsPlayed() {
        let first = makeClock()
        first.run(true)
        first.advance(by: 2)
        first.save()
        first.advance(by: 1)
        first.finish()
        let second = makeClock()
        XCTAssertEqual(second.timer, RunTimer(seconds: 3, isRunning: true))
        second.advance(by: 1)
        XCTAssertEqual(second.timer.seconds, 4)
    }

    private func makeClock(at place: RunTimerPlace) -> RunClock {
        let files: [RunTimerPlace: String] = [.disc(1): "Game 1.timer", .disc(2): "Game 2.timer", .allDiscs: "game.discs.timer"]
        return RunClock(
            stores: files.mapValues { RunTimerStoreImpl(file: URL(fileURLWithPath: "/st/" + $0), disk: fs) }, place: place
        ) { XCTFail("\($0)") }
    }

    func testTheNextDiscGoesOnWithTheSameTimer() {
        let first = makeClock(at: .allDiscs)
        first.run(true)
        first.advance(by: 5)
        first.finish()
        XCTAssertEqual(makeClock(at: .allDiscs).timer, RunTimer(seconds: 5, isRunning: true))
        XCTAssertEqual(makeClock(at: .disc(2)).timer, RunTimer())
    }

    func testBothTimersKeepTheirTimeWhenSharingChanges() {
        let clock = makeClock(at: .allDiscs)
        clock.run(true)
        clock.advance(by: 5)
        clock.move(to: .disc(1), takesTime: true)
        XCTAssertEqual(clock.timer, RunTimer(seconds: 5, isRunning: true), "it goes on as there was none")
        clock.advance(by: 2)
        clock.move(to: .allDiscs, takesTime: true)
        XCTAssertEqual(clock.timer.seconds, 5)
        clock.advance(by: 1)
        clock.move(to: .disc(1), takesTime: true)
        XCTAssertEqual(clock.timer.seconds, 7)
        clock.finish()
        XCTAssertEqual(makeClock(at: .allDiscs).timer.seconds, 6)
        XCTAssertEqual(makeClock(at: .disc(1)).timer.seconds, 7)
    }

    func testAnotherDiscWithATimerOfItsOwnStartsAtZero() {
        let clock = makeClock(at: .disc(1))
        clock.run(true)
        clock.advance(by: 5)
        clock.move(to: .disc(2), takesTime: false)
        XCTAssertEqual(clock.timer, RunTimer(isRunning: true))
        clock.move(to: .disc(1), takesTime: false)
        XCTAssertEqual(clock.timer.seconds, 5)
    }

    func testAGameOnOneDiscHasNothingToShare() {
        let clock = makeClock()
        clock.run(true)
        clock.advance(by: 1)
        clock.move(to: .allDiscs, takesTime: true)
        XCTAssertEqual(clock.timer.seconds, 1)
    }

    func testAnUntouchedTimerLeavesNoFile() {
        makeClock().finish()
        XCTAssertFalse(fs.fileExists(atPath: file.path))
    }

    func testText() {
        XCTAssertEqual(RunTimer().text, "0:00.00 (0)")
        XCTAssertEqual(RunTimer(seconds: 59.999).text, "0:59.99 (1)")
        XCTAssertEqual(RunTimer(seconds: 3723.45, starts: 12).text, "1:02:03.45 (12)")
        XCTAssertEqual(RunTimer(seconds: .nan).text, "0:00.00 (0)")
        XCTAssertEqual(RunTimer(seconds: -5).text, "0:00.00 (0)")
    }
}

final class DuplicatedInputTests: XCTestCase {
    func testAFingerOnTheDuplicateLandsWhereTheTVShowsTheSame() {
        // A TV's picture in a square window has bars above and below.
        let picture = PicturePlacement(extent: PictureFit.extent(aspectRatio: 16.0 / 9, width: 900, height: 900))
        let input = HeldInput(keys: [3], mouseButtons: [0], aimX: 1, aimY: 0.9, finger: ScreenPoint(x: 0.5, y: 0.28125))
        let seen = input.seen(in: picture)
        XCTAssertEqual(seen.finger?.x ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(seen.finger?.y ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(seen.aimX, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(seen.aimY, 1, "on the bar, so off the TV's screen")
        XCTAssertEqual(seen.keys, [3])
        XCTAssertEqual(seen.mouseButtons, [0])
        XCTAssertNil(HeldInput().seen(in: picture).finger)
    }
}
