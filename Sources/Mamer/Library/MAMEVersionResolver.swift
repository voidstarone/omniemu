import Foundation

/// Resolves the version stamp MAME's caches are keyed on (`mame -version`)
/// and remembers it, so one scan does not spawn MAME once per cache. Share
/// one resolver between the stores that key on the same executable.
final class MAMEVersionResolver: @unchecked Sendable {
    private let runner: ProcessRunner
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var resolved: [String: String] = [:]

    init(runner: ProcessRunner = ProcessRunnerImpl(), timeout: TimeInterval = 15) {
        self.runner = runner
        self.timeout = timeout
    }

    /// The version of the MAME at `executable`, or nil when it cannot be
    /// determined (missing binary, non-zero exit, deadline, empty output).
    /// A failure is not remembered — the next call probes again — and
    /// callers must not key a cache on a placeholder for it.
    /// Blocking; call off the main thread.
    func version(executable: String) -> String? {
        // Held across the probe so concurrent callers wait for the one
        // spawn instead of each starting their own.
        lock.withLock {
            if let known = resolved[executable] {
                return known
            }
            let version = probe(executable: executable)
            if let version {
                resolved[executable] = version
            }
            return version
        }
    }

    private func probe(executable: String) -> String? {
        let request = ProcessRequest(executable: executable, arguments: ["-version"], timeout: timeout)
        do {
            let result = try runner.run(request)
            guard result.succeeded else {
                NSLog("MAMEVersionResolver: %@ -version failed (status %d, timed out: %@)",
                      executable, result.terminationStatus, result.timedOut ? "yes" : "no")
                return nil
            }
            return Self.parseVersion(String(data: result.output, encoding: .utf8) ?? "")
        } catch {
            NSLog("MAMEVersionResolver: %@", error.localizedDescription)
            return nil
        }
    }

    /// First token of the first line: "0.289 (mame0289)" -> "0.289". Nil
    /// for empty output, or for a token that could not be a file-name part.
    static func parseVersion(_ output: String) -> String? {
        guard let line = output.split(whereSeparator: \.isNewline).first,
              let token = line.split(separator: " ").first,
              !token.contains("/") else { return nil }
        return String(token)
    }
}
