import Clocks
import os
import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class MicrophoneTests: XCTestCase {
    func testTheMicrophoneRunsOnlyWhileTheGameListens() {
        let time = OSAllocatedUnfairLock(initialState: 100.0), starts = OSAllocatedUnfairLock(initialState: 0)
        let buffer = MicrophoneBuffer(
            sampleRate: 100, clock: StubUptimeClock { time.withLock { $0 } }, start: { starts.withLock { $0 += 1 } }
        )
        func pass(_ seconds: Double) { time.withLock { $0 += seconds } }
        func read(_ count: Int) -> [Int16] {
            var samples = [Int16](repeating: 0, count: count)
            let found = samples.withUnsafeMutableBufferPointer { buffer.read(into: $0) }
            return Array(samples.prefix(found))
        }
        XCTAssertFalse(buffer.append([1]), "nobody asked")
        XCTAssertEqual(read(4), [])
        XCTAssertEqual(starts.withLock { $0 }, 1)
        XCTAssertTrue(buffer.append([1, 2, 3]))
        XCTAssertEqual(read(2), [1, 2])
        XCTAssertEqual(read(2), [3])
        XCTAssertTrue(buffer.append(Array(1 ... 25)))
        XCTAssertEqual(read(50), Array(16 ... 25), "old sound is dropped")
        XCTAssertEqual(starts.withLock { $0 }, 1)

        pass(3)
        XCTAssertFalse(buffer.append([1]), "the game stopped listening")
        XCTAssertEqual(read(4), [])
        XCTAssertEqual(starts.withLock { $0 }, 2)
        pass(3)
        _ = read(4)
        XCTAssertEqual(starts.withLock { $0 }, 3, "it was unplugged")
    }

    func testTheChoiceReachesThePlayer() throws {
        let required = ["--core", "/c", "--game", "/g"], support = URL(fileURLWithPath: "/s")
        for source in [CaptureSource.automatic, .device(id: "AppleUSB:1:2")] {
            for kind in CaptureKind.allCases {
                XCTAssertEqual(try PlayerOptions(arguments: required + source.arguments(for: kind), support: support).capture, [kind: source])
            }
        }
        XCTAssertEqual(try PlayerOptions(arguments: required, support: support).capture, [:])
        XCTAssertThrowsError(try PlayerOptions(arguments: required + ["--camera", "device:"], support: support))
    }
}
