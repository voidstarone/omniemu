import XCTest
@testable import mamer

final class MAMETwoGunConfigTests: XCTestCase {
    @MainActor
    func testEnsureWritesCtrlrFile() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        let url = MAMETwoGunConfig.ensure(in: tmp)

        let written = try XCTUnwrap(url)
        XCTAssertEqual(written.lastPathComponent, "mamer-guns.cfg")
        XCTAssertEqual(written.deletingLastPathComponent().lastPathComponent, "ctrlr")

        let text = try String(contentsOf: written, encoding: .utf8)
        XCTAssertTrue(text.contains("<mameconfig version=\"10\">"))
        XCTAssertTrue(text.contains("P1_LIGHTGUN_X"))
        XCTAssertTrue(text.contains("P1_LIGHTGUN_Y"))
        XCTAssertTrue(text.contains("P2_LIGHTGUN_X"))
        XCTAssertTrue(text.contains("P2_LIGHTGUN_Y"))
        XCTAssertTrue(text.contains("P1_BUTTON1"))
        XCTAssertTrue(text.contains("P2_BUTTON1"))
        // Each gun bound to its own mouse device, never the merged system
        // pointer (MOUSECODE_1).
        XCTAssertTrue(text.contains("MOUSECODE_\(MAMETwoGunConfig.player1MouseIndex)_X"))
        XCTAssertTrue(text.contains("MOUSECODE_\(MAMETwoGunConfig.player2MouseIndex)_X"))
        XCTAssertFalse(text.contains("MOUSECODE_1_X"))
        XCTAssertTrue(text.contains("MOUSECODE_\(MAMETwoGunConfig.player1MouseIndex)_BUTTON1"))
        XCTAssertTrue(text.contains("MOUSECODE_\(MAMETwoGunConfig.player2MouseIndex)_BUTTON1"))
        XCTAssertNotEqual(MAMETwoGunConfig.player1MouseIndex, MAMETwoGunConfig.player2MouseIndex)

        try? FileManager.default.removeItem(at: tmp)
    }

    @MainActor
    func testEnsureIsIdempotent() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        let first = try XCTUnwrap(MAMETwoGunConfig.ensure(in: tmp))
        let firstText = try String(contentsOf: first, encoding: .utf8)

        let second = try XCTUnwrap(MAMETwoGunConfig.ensure(in: tmp))
        XCTAssertEqual(second, first)
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), firstText)

        try? FileManager.default.removeItem(at: tmp)
    }

    @MainActor
    func testEnsureRewritesChangedContent() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        let url = try XCTUnwrap(MAMETwoGunConfig.ensure(in: tmp))
        try "stale".data(using: .utf8)!.write(to: url)

        let rewritten = try XCTUnwrap(MAMETwoGunConfig.ensure(in: tmp))
        let text = try String(contentsOf: rewritten, encoding: .utf8)
        XCTAssertTrue(text.contains("P1_LIGHTGUN_X"))
        XCTAssertFalse(text.contains("stale"))

        try? FileManager.default.removeItem(at: tmp)
    }
}
