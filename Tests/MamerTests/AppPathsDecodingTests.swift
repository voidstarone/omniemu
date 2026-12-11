import XCTest
@testable import mamer

final class AppPathsDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> AppPaths {
        try JSONDecoder().decode(AppPaths.self, from: Data(json.utf8))
    }

    func testAbsolutePathsAreUsed() throws {
        let paths = try decode(#"{"supportDirectory":"/data/support","cacheDirectory":"/data/cache"}"#)
        XCTAssertEqual(paths.supportDirectory.path, "/data/support")
        XCTAssertEqual(paths.cacheDirectory.path, "/data/cache")
    }

    func testRelativePathFallsBackToDefault() throws {
        let paths = try decode(#"{"supportDirectory":"relative/dir","cacheDirectory":"/data/cache"}"#)
        XCTAssertEqual(paths.supportDirectory, AppPaths.defaultPaths().supportDirectory)
        XCTAssertEqual(paths.cacheDirectory.path, "/data/cache")
    }

    func testWrongTypeAndMissingKeysFallBackToDefault() throws {
        let paths = try decode(#"{"supportDirectory":42}"#)
        XCTAssertEqual(paths, AppPaths.defaultPaths())
    }

    func testFileURLStringIsAccepted() throws {
        let paths = try decode(#"{"supportDirectory":"file:///data/support","cacheDirectory":"https://example.com/x"}"#)
        XCTAssertEqual(paths.supportDirectory.path, "/data/support")
        XCTAssertEqual(paths.cacheDirectory, AppPaths.defaultPaths().cacheDirectory)
    }

    func testRoundTrip() throws {
        let original = AppPaths(supportDirectory: URL(fileURLWithPath: "/a/b"), cacheDirectory: URL(fileURLWithPath: "/c/d"))
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(AppPaths.self, from: data), original)
    }
}
