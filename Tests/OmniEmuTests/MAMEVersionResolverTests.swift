import XCTest
@testable import OmniEmu

final class MAMEVersionResolverTests: XCTestCase {
    func testParseVersionTakesFirstTokenOfFirstLine() {
        XCTAssertEqual(MAMEVersionResolver.parseVersion("0.289 (mame0289)\nextra\n"), "0.289")
    }

    func testParseVersionRejectsEmptyAndPathLikeOutput() {
        XCTAssertNil(MAMEVersionResolver.parseVersion(""))
        XCTAssertNil(MAMEVersionResolver.parseVersion("\n"))
        XCTAssertNil(MAMEVersionResolver.parseVersion("../evil 1"))
    }

    func testSuccessfulVersionIsResolvedOncePerExecutable() {
        let runner = ScriptedProcessRunner.printing("0.289 (mame0289)\n")
        let resolver = MAMEVersionResolver(runner: runner)
        XCTAssertEqual(resolver.version(executable: "/a/mame"), "0.289")
        XCTAssertEqual(resolver.version(executable: "/a/mame"), "0.289")
        XCTAssertEqual(runner.requests.count, 1)
        XCTAssertEqual(runner.requests.first?.arguments, ["-version"])
        _ = resolver.version(executable: "/b/mame")
        XCTAssertEqual(runner.requests.count, 2)
    }

    func testFailureIsNotCachedAndNeverYieldsPlaceholder() {
        let runner = ScriptedProcessRunner.printing("0.289\n", status: 1)
        let resolver = MAMEVersionResolver(runner: runner)
        XCTAssertNil(resolver.version(executable: "/a/mame"))
        XCTAssertNil(resolver.version(executable: "/a/mame"))
        XCTAssertEqual(runner.requests.count, 2, "a failure is probed again")
    }

    func testTimeoutAndLaunchFailureResolveToNil() {
        let timedOut = ScriptedProcessRunner { _ in ProcessResult(terminationStatus: 15, timedOut: true) }
        XCTAssertNil(MAMEVersionResolver(runner: timedOut).version(executable: "/a/mame"))
        XCTAssertNil(MAMEVersionResolver(runner: ScriptedProcessRunner.failingToLaunch()).version(executable: "/a/mame"))
    }
}
