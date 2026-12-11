import XCTest
@testable import mamer

final class FallbackBezelGeneratorTests: XCTestCase {
    private let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    @MainActor
    func testEnsureCreatesLayAndPNG() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        FallbackBezelGenerator.ensure(mameDirectory: tmp)

        let dir = tmp
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(FallbackBezelGenerator.artworkName, isDirectory: true)

        let lay = try String(contentsOf: dir.appendingPathComponent("default.lay"), encoding: .utf8)
        XCTAssertTrue(lay.contains("<mamelayout version=\"2\">"))
        XCTAssertTrue(lay.contains("mamer-fallback") == false || lay.contains("bezel.png"))
        XCTAssertTrue(lay.contains("<screen index=\"0\">"))

        let pngURL = dir.appendingPathComponent("bezel.png")
        let data = try Data(contentsOf: pngURL)
        XCTAssertGreaterThan(data.count, 10_000)
        XCTAssertEqual([UInt8](data.prefix(8)), pngMagic)

        // Re-running is a no-op: the files stay valid and identical in size.
        FallbackBezelGenerator.ensure(mameDirectory: tmp)
        let again = try Data(contentsOf: pngURL)
        XCTAssertEqual(again.count, data.count)

        try? FileManager.default.removeItem(at: tmp)
    }

    @MainActor
    func testEnsureDoesNotOverwriteExistingPack() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dir = tmp
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(FallbackBezelGenerator.artworkName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let layURL = dir.appendingPathComponent("default.lay")
        let pngURL = dir.appendingPathComponent("bezel.png")
        try "user-custom".data(using: .utf8)!.write(to: layURL)
        try Data([1, 2, 3]).write(to: pngURL)

        FallbackBezelGenerator.ensure(mameDirectory: tmp)

        XCTAssertEqual(try String(contentsOf: layURL, encoding: .utf8), "user-custom")
        XCTAssertEqual(try Data(contentsOf: pngURL), Data([1, 2, 3]))

        try? FileManager.default.removeItem(at: tmp)
    }

    /// Unique per-test MAME directory, removed when `body` returns.
    private func withTempMAMEDirectory(_ body: (URL) throws -> Void) rethrows {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MamerBezelTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try body(tmp)
    }

    /// Regression: a failed render returned empty Data, which was written
    /// as bezel.png and then passed the "already exists" check forever.
    func testFailedRenderWritesNothingAndNextCallRegenerates() throws {
        try withTempMAMEDirectory { tmp in
            let dir = FallbackBezelGenerator.artworkDirectory(mameDirectory: tmp)
            let pngURL = FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp)

            FallbackBezelGenerator.ensure(mameDirectory: tmp, renderBezel: { nil })

            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL.path), "no bezel.png after a failed render")
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: dir.appendingPathComponent("default.lay").path),
                "no layout pointing at a bezel that does not exist"
            )

            FallbackBezelGenerator.ensure(mameDirectory: tmp)

            XCTAssertEqual([UInt8](try Data(contentsOf: pngURL).prefix(8)), pngMagic)
        }
    }

    func testEmptyRenderIsTreatedAsFailure() throws {
        try withTempMAMEDirectory { tmp in
            FallbackBezelGenerator.ensure(mameDirectory: tmp, renderBezel: { Data() })

            XCTAssertFalse(
                FileManager.default.fileExists(atPath: FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp).path)
            )
        }
    }

    /// A zero-byte bezel.png left by an older build counts as missing.
    func testExistingZeroByteBezelIsRegenerated() throws {
        try withTempMAMEDirectory { tmp in
            let dir = FallbackBezelGenerator.artworkDirectory(mameDirectory: tmp)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let pngURL = FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp)
            try Data("stale".utf8).write(to: dir.appendingPathComponent("default.lay"))
            try Data().write(to: pngURL)

            FallbackBezelGenerator.ensure(mameDirectory: tmp)

            XCTAssertEqual([UInt8](try Data(contentsOf: pngURL).prefix(8)), pngMagic)
        }
    }
}
