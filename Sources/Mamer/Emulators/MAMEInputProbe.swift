import Foundation

/// Parses the verbose input-device listing MAME prints during startup
/// ("Input: Adding mouse #N: ..." / "Input: Adding joystick #N: ...").
/// With the patched SDL build that enumerates every mouse separately
/// (GCMouse backport), this listing is the only place Mamer can learn
/// how many devices of each kind MAME sees and in which order — SDL
/// names them all "Mouse (mouse N)", so identity comes from position
/// plus the user's confirmation, not from the device.
enum MAMEInputListParser {
    enum DeviceKind: String, Equatable, Sendable {
        case mouse
        case joystick
        case lightgun
    }

    /// One device in MAME's enumeration order: kind, index (the
    /// GUNCODE_<n> / MOUSECODE_<n> / JOYCODE_<n> number) and MAME's name.
    struct Device: Equatable, Sendable {
        let kind: DeviceKind
        let index: Int
        let name: String
    }

    static func parse(_ output: String) -> [Device] {
        var result: [Device] = []
        for line in output.components(separatedBy: .newlines) {
            // "Input: Adding mouse #1: Mouse (device id: Mouse (mouse 1))"
            // "Input: Adding joystick #2: joystick (device id: ...)"
            guard let marker = line.range(of: "Input: Adding ") else { continue }
            let rest = line[marker.upperBound...]
            guard let kindEnd = rest.firstIndex(where: { $0 == " " || $0 == "#" }),
                  let kind = DeviceKind(rawValue: String(rest[..<kindEnd])),
                  let hash = rest[kindEnd...].firstIndex(of: "#") else { continue }
            let afterHash = rest[rest.index(after: hash)...]
            guard let colon = afterHash.firstIndex(of: ":") else { continue }
            let indexText = afterHash[..<colon].trimmingCharacters(in: .whitespaces)
            guard let index = Int(indexText) else { continue }
            let name = afterHash[afterHash.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            result.append(Device(kind: kind, index: index, name: name))
        }
        return result
    }

    /// Devices of one kind, in MAME's enumeration order.
    static func devices(_ all: [Device], of kind: DeviceKind) -> [Device] {
        all.filter { $0.kind == kind }
    }
}

/// Runs MAME briefly and captures its startup log, so Mamer can learn the
/// input enumeration (mice and joysticks, count and order) without a full
/// game session. The probe game can be any working set;
/// `-seconds_to_run 1` stops the run right after startup, where the input
/// listing already printed.
enum MAMEInputProbe {
    enum ProbeError: Error, LocalizedError, Equatable {
        case failedToStart(String)
        case noOutput
        /// MAME was still running at the deadline and was terminated.
        case timedOut(TimeInterval)
        /// MAME exited with a non-zero status (missing rom set, bad option).
        case failed(status: Int32, output: String)

        var errorDescription: String? {
            switch self {
            case .failedToStart(let detail): return "MAME probe failed to start: \(detail)"
            case .noOutput: return "MAME probe produced no output"
            case .timedOut(let seconds): return "MAME probe did not finish within \(Int(seconds)) seconds"
            case .failed(let status, let output):
                let detail = MAMEInputProbe.lastLine(of: output)
                return "MAME probe exited with status \(status)" + (detail.isEmpty ? "" : ": \(detail)")
            }
        }
    }

    /// `-seconds_to_run 1` ends the run by itself; anything still running
    /// after this long is wedged.
    static let defaultTimeout: TimeInterval = 30

    static func arguments(game: String) -> [String] {
        [
            "-v", "-norc",
            "-seconds_to_run", "1",
            "-video", "none", "-sound", "none",
            // The IOHID lightgun provider lists the per-gun virtual
            // devices; without it the probe would show only the SDL
            // system-pointer fake.
            "-lightgunprovider", "iohid",
            game,
        ]
    }

    /// Blocking; call off the main thread. Throws when MAME cannot start,
    /// overruns the deadline, exits non-zero or prints nothing — a failed
    /// run must never be parsed as if it were a device listing.
    static func run(
        executable: String,
        game: String,
        runner: ProcessRunner = ProcessRunnerImpl(),
        timeout: TimeInterval = defaultTimeout
    ) throws -> String {
        let request = ProcessRequest(
            executable: executable,
            arguments: arguments(game: game),
            output: .capture,
            mergesStandardError: true,
            timeout: timeout
        )
        let result: ProcessResult
        do {
            result = try runner.run(request)
        } catch {
            throw ProbeError.failedToStart(error.localizedDescription)
        }
        let output = String(decoding: result.output, as: UTF8.self)
        guard !result.timedOut else {
            throw ProbeError.timedOut(timeout)
        }
        guard result.terminationStatus == 0 else {
            throw ProbeError.failed(status: result.terminationStatus, output: output)
        }
        guard !output.isEmpty else {
            throw ProbeError.noOutput
        }
        return output
    }

    private static func lastLine(of output: String) -> String {
        output.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}
