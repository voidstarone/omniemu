import CLibretro
import XCTest
@testable import LibretroPlayerLib

final class PlayerOptionsTests: XCTestCase {
    private let support = URL(fileURLWithPath: "/support")

    func testDefaultsAndOverrides() throws {
        let plain = try PlayerOptions(arguments: ["--core", "/c.dylib", "--game", "/g.nes"], support: support)
        XCTAssertEqual(plain.savesDirectory.path, "/support/Saves")
        XCTAssertEqual(plain.systemDirectory.path, "/support/System")
        XCTAssertFalse(plain.windowed)

        let full = try PlayerOptions(
            arguments: ["--windowed", "--game", "/g.nes", "--saves", "/s", "--system", "/b", "--core", "/c.dylib"],
            support: support
        )
        XCTAssertEqual(full.savesDirectory.path, "/s")
        XCTAssertEqual(full.systemDirectory.path, "/b")
        XCTAssertTrue(full.windowed)
    }

    func testGunsStatesAndCoreSetup() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g/A.B (U).nes", "--states", "/st", "--guns", "--resume",
                        "--device", "1=516", "--device", "2=772", "--option", "a=b=c"],
            support: support
        )
        XCTAssertTrue(options.usesGuns)
        XCTAssertTrue(options.resumes)
        XCTAssertFalse(options.gunsAreZappers)
        XCTAssertEqual(options.devices, [1: 516, 2: 772])
        XCTAssertEqual(options.coreOptions, ["a": "b=c"])
        XCTAssertEqual(options.stateFiles.quick.path, "/st/A.B (U).state")
        XCTAssertEqual(options.stateFiles.suspended.path, "/st/A.B (U).suspended.state")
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

    func testAimFollowsThePictureInsideItsBlackBars() {
        // 4:3 on a 16:9 screen covers three quarters of its width.
        let extent = PictureFit.extent(aspectRatio: 4.0 / 3, width: 1920, height: 1080)
        XCTAssertEqual(extent, SIMD2(0.75, 1))
        let edge = GunState(x: 0.75, y: 0.5).aimed(atPictureCovering: extent)
        XCTAssertEqual(value(edge, RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X), 32767)
        XCTAssertEqual(value(edge, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN), 0)
        let bar = GunState(x: 0.8, y: 0).aimed(atPictureCovering: extent)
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
        var state = AnalogState()
        state.left = SIMD2(0.3, 0.3)
        state.push(with: JoypadState([.left]))
        XCTAssertEqual(state.left, SIMD2(-1, 0.3))
    }
}
