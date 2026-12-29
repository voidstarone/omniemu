import XCTest
@testable import OmniEmu

final class ProcessRunnerTests: XCTestCase {
    private var root: URL!
    private let runner = ProcessRunnerImpl(fs: RealDisk.files, drainGracePeriod: 2, killGracePeriod: 1)

    override func setUpWithError() throws {
        root = RealDisk.files.temporaryDirectory
            .appendingPathComponent("OmniEmuProcessRunnerTests-\(UUID().uuidString)", isDirectory: true)
        try RealDisk.files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? RealDisk.files.removeItem(at: root)
        root = nil
    }

    private func sh(_ script: String, output: ProcessOutputDestination = .capture,
                    mergesStandardError: Bool = false, timeout: TimeInterval = 20) -> ProcessRequest {
        ProcessRequest(executable: "/bin/sh", arguments: ["-c", script], output: output,
                       mergesStandardError: mergesStandardError, timeout: timeout)
    }

    func testCapturesOutputAndStatusZero() throws {
        let result = try runner.run(sh("printf hello"))
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(String(decoding: result.output, as: UTF8.self), "hello")
        XCTAssertEqual(result.outputByteCount, 5)
    }

    func testReportsNonZeroStatusWithoutThrowing() throws {
        let result = try runner.run(sh("exit 3"))
        XCTAssertEqual(result.terminationStatus, 3)
        XCTAssertFalse(result.succeeded)
        XCTAssertFalse(result.timedOut)
    }

    func testStandardErrorIsDiscardedUnlessMerged() throws {
        let discarded = try runner.run(sh("echo oops 1>&2"))
        XCTAssertTrue(discarded.output.isEmpty)
        let merged = try runner.run(sh("echo oops 1>&2", mergesStandardError: true))
        XCTAssertEqual(String(decoding: merged.output, as: UTF8.self), "oops\n")
    }

    func testStreamsOutputToFileCreatingParentDirectory() throws {
        let url = root.appendingPathComponent("nested/out.txt")
        let result = try runner.run(sh("printf abc", output: .file(url)))
        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(result.output.isEmpty)
        XCTAssertEqual(result.outputByteCount, 3)
        XCTAssertEqual(try RealDisk.files.text(of: url), "abc")
    }

    func testLargeOutputDoesNotDeadlockOnFullPipe() throws {
        let result = try runner.run(sh("head -c 1048576 /dev/zero"))
        XCTAssertEqual(result.outputByteCount, 1_048_576)
    }

    func testDeadlineTerminatesWedgedChild() throws {
        let result = try runner.run(sh("sleep 30", timeout: 0.3))
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.succeeded)
    }

    func testMissingExecutableThrowsLaunchFailed() {
        let request = ProcessRequest(executable: root.appendingPathComponent("nope").path, arguments: [], timeout: 5)
        XCTAssertThrowsError(try runner.run(request)) { error in
            guard case ProcessRunnerError.launchFailed = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
    }

    func testUnopenableOutputFileThrowsBeforeLaunch() throws {
        // A regular file where the output's parent directory should be.
        let blocker = root.appendingPathComponent("blocker")
        try RealDisk.files.writeData(Data(), to: blocker, options: [])
        let url = blocker.appendingPathComponent("out.txt")
        XCTAssertThrowsError(try runner.run(sh("printf x", output: .file(url)))) { error in
            guard case ProcessRunnerError.cannotOpenOutput = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
    }
}
