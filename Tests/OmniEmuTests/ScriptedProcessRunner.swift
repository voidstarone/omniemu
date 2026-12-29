import XCTest
@testable import OmniEmu

/// ProcessRunner fake: records every request and answers from a closure, so
/// tests never spawn a real process.
final class ScriptedProcessRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ProcessRequest] = []
    private let handler: @Sendable (ProcessRequest) throws -> ProcessResult

    init(handler: @escaping @Sendable (ProcessRequest) throws -> ProcessResult) {
        self.handler = handler
    }

    /// A child that prints `text` and exits with `status`. For a `.file`
    /// destination the text is written to that file on `disk`, as the real
    /// runner would stream it.
    static func printing(_ text: String, status: Int32 = 0, onto disk: FileWriting? = nil) -> ScriptedProcessRunner {
        ScriptedProcessRunner { request in
            let data = Data(text.utf8)
            switch request.output {
            case .capture:
                return ProcessResult(terminationStatus: status, output: data)
            case .file(let url):
                try XCTUnwrap(disk, "a file destination needs a disk").put(data, at: url)
                return ProcessResult(terminationStatus: status, outputByteCount: data.count)
            }
        }
    }

    /// A runner whose executable cannot be launched.
    static func failingToLaunch() -> ScriptedProcessRunner {
        ScriptedProcessRunner { request in
            throw ProcessRunnerError.launchFailed(executable: request.executable, reason: "no such file")
        }
    }

    var requests: [ProcessRequest] {
        lock.withLock { recorded }
    }

    func run(_ request: ProcessRequest) throws -> ProcessResult {
        lock.withLock { recorded.append(request) }
        return try handler(request)
    }
}
