import XCTest
@testable import OmniEmu

final class MAMEOutputParserTests: XCTestCase {
    private var buffer = Data()

    private func parse(_ text: String) -> [MAMEOutputEvent] {
        MAMEOutputParser.parse(accumulating: &buffer, chunk: Data(text.utf8))
    }

    func testParsesGameStartStopAndOutputLines() {
        let events = parse("mame_start = opwolf\r\nP1_Gun_Recoil = 1\r\nmame_stop = opwolf\r\n")
        XCTAssertEqual(events, [
            .gameStart("opwolf"),
            .output(name: "P1_Gun_Recoil", value: 1),
            .gameStop("opwolf"),
        ])
    }

    func testSplitsLinesAcrossChunks() {
        let first = parse("mame_start =")
        XCTAssertTrue(first.isEmpty, "incomplete line must stay in the buffer")
        let second = parse(" opwolf\r\nP1_Recoil")
        XCTAssertEqual(second, [.gameStart("opwolf")])
        let third = parse(" = 0\n")
        XCTAssertEqual(third, [.output(name: "P1_Recoil", value: 0)])
    }

    func testHandlesLoneLFAndTrimsWhitespace() {
        let events = parse("  P2_Gun_Recoil = 1\n  damage = 0\n")
        XCTAssertEqual(events, [
            .output(name: "P2_Gun_Recoil", value: 1),
            .output(name: "damage", value: 0),
        ])
    }

    func testSkipsGarbageLines() {
        let events = parse("hello\r\ngarbage line\r\nP1_Recoil = 1\r\n")
        XCTAssertEqual(events, [.output(name: "P1_Recoil", value: 1)])
    }

    func testParsesFloatValuesAsInt() {
        let events = parse("analog = 0.75\r\n")
        XCTAssertEqual(events, [.output(name: "analog", value: 1)])
    }

    func testRejectsNonFiniteOutOfRangeAndGarbageValues() {
        let values = [
            "nan", "-nan", "inf", "-inf", "Infinity",
            "1e300", "-1e300",
            "garbage",
            "999999999999999999999999999999", // out of Int range
            "9223372036854775808",            // Int.max + 1
        ]
        for value in values {
            XCTAssertNil(MAMEOutputParser.parseLine("P1_Ammo = \(value)"), value)
        }
    }

    func testSkipsOutputsWithUnparseableValues() {
        let events = parse("""
        P1_Ammo = nan\r
        P1_Ammo = inf\r
        P1_Ammo = 1e300\r
        P1_Ammo = garbage\r
        P1_Recoil = 1\r
        """)
        XCTAssertEqual(events, [.output(name: "P1_Recoil", value: 1)])
    }

    func testCapsUnterminatedLineAndDiscardsItsTail() {
        let overlong = String(repeating: "x", count: MAMEOutputParser.maxLineLength + 1)
        XCTAssertTrue(parse(overlong).isEmpty)
        XCTAssertLessThanOrEqual(buffer.count, MAMEOutputParser.maxLineLength)

        // The remainder of the dropped line must not become an event.
        let events = parse("\r\nP1_Recoil = 1\r\n")
        XCTAssertEqual(events, [.output(name: "P1_Recoil", value: 1)])
    }

    func testBufferStaysBoundedAcrossChunksWithoutTerminator() {
        let chunk = Data(repeating: 0x41, count: 1024)
        for _ in 0..<8 {
            XCTAssertTrue(MAMEOutputParser.parse(accumulating: &buffer, chunk: chunk).isEmpty)
            XCTAssertLessThanOrEqual(buffer.count, MAMEOutputParser.maxLineLength)
        }
        let events = parse("\r\nP1_Recoil = 1\r\n")
        XCTAssertEqual(events, [.output(name: "P1_Recoil", value: 1)])
    }
}
