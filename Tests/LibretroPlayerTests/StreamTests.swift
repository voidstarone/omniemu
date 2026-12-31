@testable import LibretroPlayerLib
import XCTest

final class StreamTests: XCTestCase {
    func testAFrameIsSplitAndNumbered() {
        let frame = Data((0 ..< 3000).map { UInt8($0 % 251) })
        let packets = StreamPacket.video(frame, number: 9, isKeyFrame: true, session: 4)
        XCTAssertTrue(packets.map(\.payload.count) == [1200, 1200, 600])
        XCTAssertTrue(packets.map(\.part) == [0, 1, 2])
        XCTAssertTrue(packets.allSatisfy { $0.parts == 3 && $0.number == 9 && $0.isKeyFrame && $0.session == 4 })
        XCTAssertTrue(packets.reduce(Data()) { $0 + $1.payload } == frame)
        XCTAssertTrue(StreamPacket.video(Data(), number: 1, isKeyFrame: false, session: 1).isEmpty)
    }

    /// The very bytes `TVApp/src/packet.c` reads.
    func testAPacketHasTheLayoutTheTVReads() {
        var packet = StreamPacket(session: 0x0403_0201, kind: .video, payload: Data([0xAA]))
        packet.isKeyFrame = true
        packet.number = 0x0807_0605
        packet.part = 0x0A09
        packet.parts = 0x0C0B
        XCTAssertTrue(Array(packet.data) == [0x4F, 0x45, 0x4D, 0x31, 1, 2, 3, 4, 2, 1, 0, 0, 5, 6, 7, 8, 9, 10, 11, 12, 0xAA])
        XCTAssertTrue(StreamPacket(packet.data) == packet)
        XCTAssertTrue(StreamPacket(Data(packet.data.dropFirst())) == nil)
        XCTAssertTrue(StreamPacket(Data([1, 2])) == nil)
    }

    func testAStatusIsRead() throws {
        var packet = StreamPacket(session: 1, kind: .status, payload: Data([5, 0, 0, 0, 2, 0, 0, 0, 0xFF, 0xFF, 30, 0, 1, 0, 0, 0]))
        packet.number = 45
        let status = try XCTUnwrap(StreamStatus(packet))
        XCTAssertTrue(status.frame == 45 && status.delivered == 5 && status.lost == 2)
        XCTAssertTrue(status.waitingFrames == nil && status.waitingSoundMilliseconds == 30 && status.needsKeyFrame)
        XCTAssertFalse(status.isPaused)
        packet.payload[13] = 1
        XCTAssertTrue(StreamStatus(packet)?.isPaused == true && StreamStatus(packet)?.hasCamera == false)
        packet.payload[14] = 1
        XCTAssertTrue(StreamStatus(packet)?.hasCamera == true)
        XCTAssertTrue(StreamStatus(StreamPacket(session: 1, kind: .status)) == nil)
    }

    func testAGunOfTheTVIsReadAsOneOfTheDriver() throws {
        let packet = StreamPacket(session: 1, kind: .gun, payload: Data([2, 1, 0xFF, 0x0F, 0, 0, 0, 0, 0, 0, 0b1001, 0]))
        let gun = try XCTUnwrap(StreamedGun(packet))
        let state = try XCTUnwrap(GunState(stickReport: gun.report))
        XCTAssertEqual(gun.slot, 2)
        XCTAssertTrue(state.x == 1 && state.y == -1 && state.trigger && state.start && !state.offscreenShot)
        let later = try XCTUnwrap(StreamedGun(StreamPacket(session: 1, kind: .gun, payload: Data([2, 1] + [UInt8](repeating: 0, count: 10)))))
        let both = try XCTUnwrap(GunState(stickReport: later.holding(buttonsOf: gun).report))
        XCTAssertTrue(both.trigger && both.x == -1, "a short pull still counts, at the latest aim")
        XCTAssertNil(StreamedGun(StreamPacket(session: 1, kind: .gun, payload: Data([3] + [UInt8](repeating: 0, count: 11)))))
        XCTAssertNil(StreamedGun(StreamPacket(session: 1, kind: .gun, payload: Data([1, 1]))))
    }

    func testSoundComesOutAtTheRightRate() {
        var resampler = SoundResampler(outputRate: 48000)
        var frames = 0
        for _ in 0 ..< 60 {
            let out = resampler.resample([Int16](repeating: 1000, count: 735 * 2), inputRate: 44100)
            frames += out.count / 2
            XCTAssertTrue(out.last == 1000)
        }
        XCTAssertTrue(abs(frames - 48000) <= 2)
        XCTAssertTrue(resampler.resample([.min, .max, .min, .max], inputRate: 48000, volume: 0.5).allSatisfy { abs(Int($0)) <= 16384 })
        XCTAssertTrue(resampler.resample([1, 2], inputRate: 0).isEmpty)
    }

    func testTheDestinationIsTakenFromTheArguments() throws {
        var arguments = ["--core", "a", "--stream", "10.0.0.5", "--game", "b"]
        XCTAssertTrue(try StreamDestination(takingFrom: &arguments)?.address == "10.0.0.5")
        XCTAssertTrue(arguments == ["--core", "a", "--game", "b"])
        XCTAssertTrue(try StreamDestination(takingFrom: &arguments) == nil)
        var bad = ["--stream", "tv"]
        XCTAssertThrowsError(try StreamDestination(takingFrom: &bad)) { XCTAssertEqual($0 as? PlayerOptions.ParseError, PlayerOptions.ParseError.malformed("--stream tv")) }
        var short = ["--stream"]
        XCTAssertThrowsError(try StreamDestination(takingFrom: &short)) { XCTAssertEqual($0 as? PlayerOptions.ParseError, PlayerOptions.ParseError.missingValue("--stream")) }
    }
}
