import Foundation

/// Where a child process's standard output goes.
enum ProcessOutputDestination: Sendable, Equatable {
    /// Buffered in memory and returned as `ProcessResult.output`. Only for
    /// output known to be small.
    case capture
    /// Streamed in chunks to a file, which is created (with its parent
    /// directory) or truncated first. For output too large to buffer.
    case file(URL)
}

/// One blocking run of a helper executable.
struct ProcessRequest: Sendable, Equatable {
    var executable: String
    var arguments: [String]
    var output: ProcessOutputDestination
    /// True sends standard error to the same destination as standard
    /// output; false discards it.
    var mergesStandardError: Bool
    /// The child is terminated when it has not exited after this long.
    var timeout: TimeInterval

    init(
        executable: String,
        arguments: [String],
        output: ProcessOutputDestination = .capture,
        mergesStandardError: Bool = false,
        timeout: TimeInterval
    ) {
        self.executable = executable
        self.arguments = arguments
        self.output = output
        self.mergesStandardError = mergesStandardError
        self.timeout = timeout
    }
}

/// How a run ended. A run that was launched always produces a result, even
/// when the child failed or was terminated by the deadline.
struct ProcessResult: Sendable, Equatable {
    /// Exit status, or the signal number when the child was killed.
    var terminationStatus: Int32
    /// True when the deadline passed and the child was terminated.
    var timedOut: Bool
    /// Captured output; empty for `.file` destinations.
    var output: Data
    /// Bytes the child wrote, whichever destination they went to.
    var outputByteCount: Int

    init(terminationStatus: Int32, timedOut: Bool = false, output: Data = Data(), outputByteCount: Int? = nil) {
        self.terminationStatus = terminationStatus
        self.timedOut = timedOut
        self.output = output
        self.outputByteCount = outputByteCount ?? output.count
    }

    /// Exited with status 0 before the deadline.
    var succeeded: Bool {
        terminationStatus == 0 && !timedOut
    }
}

/// Failures that prevent a run from starting at all.
enum ProcessRunnerError: Error, LocalizedError, Equatable {
    case cannotOpenOutput(path: String, reason: String)
    case launchFailed(executable: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .cannotOpenOutput(let path, let reason):
            return "cannot open \(path) for writing: \(reason)"
        case .launchFailed(let executable, let reason):
            return "failed to run \(executable): \(reason)"
        }
    }
}

/// Runs a helper executable to completion: output draining, a deadline and
/// the exit status in one place, so callers never hand-roll pipes,
/// semaphores and watchdog timers. Blocking; call off the main thread.
protocol ProcessRunner: Sendable {
    /// Throws `ProcessRunnerError` when the run cannot start. A child that
    /// fails or times out is reported through the result, not thrown.
    func run(_ request: ProcessRequest) throws -> ProcessResult
}

/// Production runner backed by `Process`.
struct ProcessRunnerImpl: ProcessRunner {
    private let fs: FileSystem
    /// How long to wait for the output pipe to reach end-of-file after the
    /// child exited (a grandchild can keep the pipe open).
    private let drainGracePeriod: TimeInterval
    /// How long a child gets to honour SIGTERM before it is killed.
    private let killGracePeriod: TimeInterval

    init(fs: FileSystem = DefaultFileSystem(), drainGracePeriod: TimeInterval = 10, killGracePeriod: TimeInterval = 5) {
        self.fs = fs
        self.drainGracePeriod = drainGracePeriod
        self.killGracePeriod = killGracePeriod
    }

    func run(_ request: ProcessRequest) throws -> ProcessResult {
        // The destination is opened before the child is spawned, so no
        // failure here can leave a child running against a pipe nobody
        // drains.
        let sink = try OutputSink(destination: request.output, fs: fs)
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.executable)
        process.arguments = request.arguments
        process.standardOutput = pipe
        process.standardError = request.mergesStandardError ? pipe : FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            _ = sink.finish()
            throw ProcessRunnerError.launchFailed(executable: request.executable, reason: error.localizedDescription)
        }

        // Drain concurrently: a child that fills the pipe buffer blocks
        // forever on write, so reading must not wait for the exit. A work
        // item (not a semaphore) makes the drain joinable, because waiting
        // on a work item donates the caller's QoS to it and so avoids a
        // priority inversion when the caller runs at a higher QoS.
        let reader = pipe.fileHandleForReading
        let drain = DispatchWorkItem(qos: DispatchQoS(qosClass: DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default,
                                                      relativePriority: 0),
                                     flags: .enforceQoS) {
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                sink.write(chunk)
            }
        }
        DispatchQueue.global().async(execute: drain)

        // Deadline: a wedged child must not block the caller forever.
        let child = ChildProcess(process)
        let killGracePeriod = self.killGracePeriod
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + request.timeout)
        watchdog.setEventHandler {
            child.terminateForDeadline()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killGracePeriod) {
                child.killIfRunning()
            }
        }
        watchdog.resume()

        process.waitUntilExit()
        watchdog.cancel()

        // End-of-file arrives once every writer closed the pipe.
        // On timeout the drain keeps reading until the grandchild closes the
        // pipe; the sink ignores whatever arrives after `finish()`.
        if drain.wait(timeout: .now() + drainGracePeriod) == .timedOut {
            NSLog("ProcessRunner: output drain of %@ timed out", request.executable)
        }
        let collected = sink.finish()
        return ProcessResult(
            terminationStatus: process.terminationStatus,
            timedOut: child.timedOut,
            output: collected.data,
            outputByteCount: collected.byteCount
        )
    }
}

/// The running child as seen from the watchdog queue. `Process` is only
/// asked to terminate from there, which it supports from any thread.
private final class ChildProcess: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var deadlinePassed = false

    init(_ process: Process) {
        self.process = process
    }

    var timedOut: Bool {
        lock.withLock { deadlinePassed }
    }

    func terminateForDeadline() {
        guard process.isRunning else { return }
        lock.withLock { deadlinePassed = true }
        process.terminate()
    }

    /// SIGTERM can be ignored; SIGKILL cannot.
    func killIfRunning() {
        guard process.isRunning else { return }
        _ = kill(process.processIdentifier, SIGKILL)
    }
}

/// Receives the child's output on the pipe queue and hands the total back
/// to the calling thread, so the state lives behind a lock.
private final class OutputSink: @unchecked Sendable {
    private let lock = NSLock()
    private var fileHandle: FileHandle?
    private var buffer = Data()
    private var byteCount = 0
    private var finished = false

    init(destination: ProcessOutputDestination, fs: FileSystem) throws {
        guard case .file(let url) = destination else { return }
        do {
            // `FileHandle(forWritingTo:)` throws for a file that does not
            // exist, so the file is created (or truncated) first.
            try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fs.writeData(Data(), to: url, options: [])
            fileHandle = try FileHandle(forWritingTo: url)
        } catch {
            throw ProcessRunnerError.cannotOpenOutput(path: url.path, reason: error.localizedDescription)
        }
    }

    func write(_ chunk: Data) {
        lock.withLock {
            guard !finished else { return }
            byteCount += chunk.count
            if let fileHandle {
                try? fileHandle.write(contentsOf: chunk)
            } else {
                buffer.append(chunk)
            }
        }
    }

    /// Closes the file (if any) and returns what was collected.
    func finish() -> (data: Data, byteCount: Int) {
        lock.withLock {
            finished = true
            try? fileHandle?.close()
            fileHandle = nil
            return (buffer, byteCount)
        }
    }
}
