import XCTest
@testable import mamer

final class MAMEInputProbeRunTests: XCTestCase {
    func testReturnsOutputOfSuccessfulRun() throws {
        let runner = ScriptedProcessRunner.printing("Input: Adding mouse #1: Mouse\n")
        let output = try MAMEInputProbe.run(executable: "/m/mame", game: "puckman", runner: runner, timeout: 7)
        XCTAssertEqual(output, "Input: Adding mouse #1: Mouse\n")
        let request = try XCTUnwrap(runner.requests.first)
        XCTAssertEqual(request.arguments, MAMEInputProbe.arguments(game: "puckman"))
        XCTAssertTrue(request.mergesStandardError)
        XCTAssertEqual(request.timeout, 7)
    }

    func testNonZeroExitIsFailureNotParsedAsListing() {
        let runner = ScriptedProcessRunner.printing("Input: Adding mouse #1: Mouse\nrom not found\n", status: 1)
        XCTAssertThrowsError(try MAMEInputProbe.run(executable: "/m/mame", game: "g", runner: runner)) { error in
            XCTAssertEqual(error as? MAMEInputProbe.ProbeError,
                           .failed(status: 1, output: "Input: Adding mouse #1: Mouse\nrom not found\n"))
        }
    }

    func testDeadlineIsReportedAsTimeout() {
        let runner = ScriptedProcessRunner { _ in ProcessResult(terminationStatus: 15, timedOut: true) }
        XCTAssertThrowsError(try MAMEInputProbe.run(executable: "/m/mame", game: "g", runner: runner, timeout: 3)) { error in
            XCTAssertEqual(error as? MAMEInputProbe.ProbeError, .timedOut(3))
        }
    }

    func testEmptyOutputAndLaunchFailure() {
        XCTAssertThrowsError(try MAMEInputProbe.run(executable: "/m/mame", game: "g", runner: ScriptedProcessRunner.printing(""))) { error in
            XCTAssertEqual(error as? MAMEInputProbe.ProbeError, .noOutput)
        }
        XCTAssertThrowsError(try MAMEInputProbe.run(executable: "/m/mame", game: "g", runner: ScriptedProcessRunner.failingToLaunch())) { error in
            guard case MAMEInputProbe.ProbeError.failedToStart = error else { return XCTFail("unexpected \(error)") }
        }
    }
}
