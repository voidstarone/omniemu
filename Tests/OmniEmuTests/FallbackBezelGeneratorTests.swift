import XCTest
@testable import OmniEmu

final class FallbackBezelGeneratorTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    @MainActor
    func testEnsureCreatesLayAndPNG() throws {
        let tmp = fs.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs)

        let dir = tmp
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(FallbackBezelGenerator.artworkName, isDirectory: true)

        let lay = try fs.text(of: dir.appendingPathComponent("default.lay"))
        XCTAssertTrue(lay.contains("<mamelayout version=\"2\">"))
        XCTAssertTrue(lay.contains("omniemu-fallback") == false || lay.contains("bezel.png"))
        XCTAssertTrue(lay.contains("<screen index=\"0\">"))

        let pngURL = dir.appendingPathComponent("bezel.png")
        let data = try fs.readData(from: pngURL)
        XCTAssertGreaterThan(data.count, 10_000)
        XCTAssertEqual([UInt8](data.prefix(8)), pngMagic)

        // Re-running is a no-op: the files stay valid and identical in size.
        FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs)
        let again = try fs.readData(from: pngURL)
        XCTAssertEqual(again.count, data.count)

        try? fs.removeItem(at: tmp)
    }

    @MainActor
    func testEnsureDoesNotOverwriteExistingPack() throws {
        let tmp = fs.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dir = tmp
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(FallbackBezelGenerator.artworkName, isDirectory: true)
        try fs.createDirectory(at: dir, withIntermediateDirectories: true)
        let layURL = dir.appendingPathComponent("default.lay")
        let pngURL = dir.appendingPathComponent("bezel.png")
        try fs.writeData(Data("user-custom".utf8), to: layURL, options: [])
        try fs.writeData(Data([1, 2, 3]), to: pngURL, options: [])

        FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs)

        XCTAssertEqual(try fs.text(of: layURL), "user-custom")
        XCTAssertEqual(try fs.readData(from: pngURL), Data([1, 2, 3]))

        try? fs.removeItem(at: tmp)
    }

    /// Unique per-test MAME directory, removed when `body` returns.
    private func withTempMAMEDirectory(_ body: (URL) throws -> Void) rethrows {
        let tmp = fs.temporaryDirectory
            .appendingPathComponent("OmniEmuBezelTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fs.removeItem(at: tmp) }
        try body(tmp)
    }

    /// Regression: a failed render returned empty Data, which was written
    /// as bezel.png and then passed the "already exists" check forever.
    func testFailedRenderWritesNothingAndNextCallRegenerates() throws {
        try withTempMAMEDirectory { tmp in
            let dir = FallbackBezelGenerator.artworkDirectory(mameDirectory: tmp)
            let pngURL = FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp)

            FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs, renderBezel: { nil })

            XCTAssertFalse(fs.fileExists(atPath: pngURL.path), "no bezel.png after a failed render")
            XCTAssertFalse(
                fs.fileExists(atPath: dir.appendingPathComponent("default.lay").path),
                "no layout pointing at a bezel that does not exist"
            )

            FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs)

            XCTAssertEqual([UInt8](try fs.readData(from: pngURL).prefix(8)), pngMagic)
        }
    }

    func testEmptyRenderIsTreatedAsFailure() throws {
        try withTempMAMEDirectory { tmp in
            FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs, renderBezel: { Data() })

            XCTAssertFalse(
                fs.fileExists(atPath: FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp).path)
            )
        }
    }

    /// A zero-byte bezel.png left by an older build counts as missing.
    func testExistingZeroByteBezelIsRegenerated() throws {
        try withTempMAMEDirectory { tmp in
            let dir = FallbackBezelGenerator.artworkDirectory(mameDirectory: tmp)
            try fs.createDirectory(at: dir, withIntermediateDirectories: true)
            let pngURL = FallbackBezelGenerator.bezelImageURL(mameDirectory: tmp)
            try fs.writeData(Data("stale".utf8), to: dir.appendingPathComponent("default.lay"), options: [])
            try fs.writeData(Data(), to: pngURL, options: [])

            FallbackBezelGenerator.ensure(mameDirectory: tmp, fs: fs)

            XCTAssertEqual([UInt8](try fs.readData(from: pngURL).prefix(8)), pngMagic)
        }
    }
}
