import Clocks
@testable import LibretroPlayerLib
import PlayerControl
import XCTest

final class BeetlePSXActivityReaderTests: XCTestCase {
    private func number(_ value: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(value).littleEndian, Array.init) }

    private func section(_ name: String, _ values: [(name: String, bytes: [UInt8])]) -> [UInt8] {
        let body = values.flatMap { [UInt8($0.name.utf8.count)] + Array($0.name.utf8) + number($0.bytes.count) + $0.bytes }
        return Array(name.utf8) + [UInt8](repeating: 0, count: 32 - name.utf8.count) + number(body.count) + body
    }

    private func state(status: Int = 0, mode: UInt8 = 0, clock: UInt8 = 0, work: UInt8 = 0) -> [UInt8] {
        [UInt8](repeating: 7, count: 32)
            // A program's memory may hold anything, such as a section's name.
            + section("CPU", [("RAM", Array("CDC".utf8) + [UInt8](repeating: 0, count: 40))])
            + section("CDC", [("cdc->DriveStatus", number(status)), ("cdc->Mode", [mode])])
            + section("MDEC", [("ClockCounter", [clock]), ("OutFIFO", [work])])
    }

    private func activity(_ state: [UInt8]) -> DiscActivity? {
        state.withUnsafeBytes { BeetlePSXActivityReader().activity(in: $0) }
    }

    func testTheDriveReadsDataOrPlaysSound() {
        XCTAssertEqual(activity(state(status: 5))?.readsData, true)
        XCTAssertEqual(activity(state(status: 0))?.readsData, false)
        XCTAssertEqual(activity(state(status: 5, mode: 0x40))?.readsData, false)
    }

    func testTheDecodersClockIsNoWork() {
        XCTAssertEqual(activity(state(clock: 1)), activity(state(clock: 2)))
        XCTAssertNotEqual(activity(state(work: 1)), activity(state(work: 2)))
    }

    func testDamagedStatesTellNothing() {
        let whole = state(status: 5)
        for length in 0 ..< whole.count { XCTAssertNil(activity(Array(whole.prefix(length))), "\(length)") }
        XCTAssertNil(activity([UInt8](repeating: 0xFF, count: 200)))
    }
}

final class RunHoldDetectorTests: XCTestCase {
    private let menu = PictureSample(points: [UInt8](repeating: 100, count: 3072))

    /// Another picture every time.
    private func play(_ look: Int) -> PictureSample { PictureSample(points: (0 ..< 3072).map { UInt8(($0 * 37 + look * 50) % 256) }) }

    func testAPictureThatStandsStillAfterStartIsAPause() {
        var detector = PauseScreenDetector()
        func look(_ picture: PictureSample, start: Bool = false) -> Int? { detector.look(at: GameLook(picture: picture, isStartHeld: start)) }
        for number in 0 ..< 10 { XCTAssertNil(look(play(number))) }
        XCTAssertNil(look(play(10), start: true))
        XCTAssertNil(look(menu))
        let looks = (0 ..< 5).map { _ in look(menu) }
        XCTAssertEqual(looks, [nil, nil, nil, nil, 5])
        XCTAssertEqual(look(menu), 0)
        XCTAssertNil(look(menu, start: true), "Start ends it")
    }

    func testMovementEndsAPause() {
        var detector = PauseScreenDetector()
        _ = detector.look(at: GameLook(picture: menu, isStartHeld: true))
        for _ in 0 ..< 6 { _ = detector.look(at: GameLook(picture: menu)) }
        XCTAssertEqual(detector.look(at: GameLook(picture: menu)), 0)
        XCTAssertNil(detector.look(at: GameLook(picture: play(1))))
        XCTAssertNil(detector.look(at: GameLook(picture: menu)))
    }

    func testStandingStillWithoutStartIsNoPause() {
        var detector = PauseScreenDetector()
        for _ in 0 ..< 60 { XCTAssertNil(detector.look(at: GameLook(picture: menu))) }
    }

    func testLoadingBridgesShortRestsAndIgnoresASingleBit() {
        var detector = LoadingDetector()
        let found = [1, 0, 0, 0, 1, 1, 0, 0, 1, 0, 0, 0].map {
            detector.look(at: GameLook(disc: DiscActivity(readsData: $0 == 1, filmDecoder: 0)))
        }
        XCTAssertEqual(found, [nil, nil, nil, nil, nil, 1, 1, 1, 4, 4, 4, nil])
    }

    func testAFilmReadFromTheDiscIsNoLoading() {
        var detector = LoadingDetector()
        let found = (0 ..< 12).map {
            detector.look(at: GameLook(disc: DiscActivity(readsData: true, filmDecoder: UInt64(max($0 - 4, 0)))))
        }
        XCTAssertEqual(found.map { $0 != nil }, [false, true, true, true, true, true] + [Bool](repeating: false, count: 6))
    }

    func testAFilmKeepsTheDecoderBusy() {
        var detector = FilmDetector()
        let found = [1, 1, 2, 2, 2, 2, 3, 4, 5, 5, 5, 5].map {
            detector.look(at: GameLook(disc: DiscActivity(readsData: true, filmDecoder: $0)))
        }
        XCTAssertEqual(found.map { $0 != nil }, [false, false, false, false, false, false, false, true, true, true, true, false])
    }
}

@MainActor
final class RunWatchTests: XCTestCase {
    private final class FakeGame: GameLooking {
        var readsData = false
        var playsFilm = false
        private var work: UInt64 = 0
        private(set) var looks: [Bool] = []
        func look(withDisc needsDisc: Bool) -> GameLook {
            looks.append(needsDisc)
            if playsFilm { work += 1 }
            return GameLook(disc: needsDisc ? DiscActivity(readsData: readsData, filmDecoder: work) : nil)
        }
    }

    private let game = FakeGame()

    private func makeWatch(_ chosen: Set<RunHold>) -> RunWatch {
        RunWatch(game: game, detectors: [PauseScreenDetector(), LoadingDetector(), FilmDetector()], chosen: chosen)
    }

    func testItLooksOnlyForWhatWasChosen() {
        let watch = makeWatch(RunHold.usual)
        for _ in 0 ..< 60 { XCTAssertEqual(watch.frameRan(), 0) }
        XCTAssertEqual(game.looks, [])
        watch.chosen = [.gamePause]
        for _ in 0 ..< 60 { _ = watch.frameRan() }
        XCTAssertEqual(game.looks, [Bool](repeating: false, count: 10), "the disc costs most")
    }

    func testTimeBeforeAWaitWasNoticedIsReturned() {
        let watch = makeWatch([.loading])
        game.readsData = true
        let returned = (0 ..< 18).map { _ in watch.frameRan() }
        XCTAssertEqual(returned.reduce(0, +), 6)
        XCTAssertEqual(watch.current, .loading)
        watch.startAfresh()
        XCTAssertNil(watch.current)
        for _ in 0 ..< 12 { _ = watch.frameRan() }
        XCTAssertEqual(watch.current, .loading)
        watch.chosen = []
        XCTAssertNil(watch.current)
    }

    func testFilmsAreNoticedWithoutStoppingTheTimer() {
        let watch = makeWatch(RunHold.usual)
        watch.looksForFilms = true
        game.playsFilm = true
        for _ in 0 ..< 24 { XCTAssertEqual(watch.frameRan(), 0) }
        XCTAssertTrue(watch.isFilmPlaying)
        XCTAssertNil(watch.current)
        game.playsFilm = false
        for _ in 0 ..< 24 { _ = watch.frameRan() }
        XCTAssertFalse(watch.isFilmPlaying)
    }
}

final class FastForwardTests: XCTestCase {
    /// How many frames of that length run.
    private func frames(lasting length: Double, until last: Int = .max) -> Int {
        var time = 0.0, frames = 0
        FastForward(clock: StubUptimeClock { time }).run(while: { frames < last }, frame: {
            time += length
            frames += 1
        })
        return frames
    }

    func testItLeavesTimeToDrawAndStopsWithTheFilm() {
        XCTAssertEqual(frames(lasting: 0.004), 3)
        XCTAssertEqual(frames(lasting: 0), FastForward.mostFrames)
        XCTAssertEqual(frames(lasting: 0, until: 4), 4)
        XCTAssertEqual(frames(lasting: 1, until: 0), 0)
    }
}
