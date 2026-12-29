import XCTest
@testable import OmniEmu

final class AppPathsDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> AppPaths {
        try JSONDecoder.forConfig().decode(AppPaths.self, from: Data(json.utf8))
    }

    func testAbsolutePathsAreUsed() throws {
        let paths = try decode(#"{"supportDirectory":"/data/support","cacheDirectory":"/data/cache"}"#)
        XCTAssertEqual(paths.supportDirectory.path, "/data/support")
        XCTAssertEqual(paths.cacheDirectory.path, "/data/cache")
    }

    func testRelativePathFallsBackToDefault() throws {
        let paths = try decode(#"{"supportDirectory":"relative/dir","cacheDirectory":"/data/cache"}"#)
        XCTAssertEqual(paths.supportDirectory, ConfigSurroundings.fixture.paths.supportDirectory)
        XCTAssertEqual(paths.cacheDirectory.path, "/data/cache")
    }

    func testWrongTypeAndMissingKeysFallBackToDefault() throws {
        let paths = try decode(#"{"supportDirectory":42}"#)
        XCTAssertEqual(paths, ConfigSurroundings.fixture.paths)
    }

    func testFileURLStringIsAccepted() throws {
        let paths = try decode(#"{"supportDirectory":"file:///data/support","cacheDirectory":"https://example.com/x"}"#)
        XCTAssertEqual(paths.supportDirectory.path, "/data/support")
        XCTAssertEqual(paths.cacheDirectory, ConfigSurroundings.fixture.paths.cacheDirectory)
    }

    func testRoundTrip() throws {
        let original = AppPaths(supportDirectory: URL(fileURLWithPath: "/a/b"), cacheDirectory: URL(fileURLWithPath: "/c/d"))
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try decode(String(decoding: data, as: UTF8.self)), original)
    }
}
