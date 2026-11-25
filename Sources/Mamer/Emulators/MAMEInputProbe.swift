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
    enum ProbeError: Error, LocalizedError {
        case failedToStart(String)
        case noOutput

        var errorDescription: String? {
            switch self {
            case .failedToStart(let detail): return "MAME probe failed to start: \(detail)"
            case .noOutput: return "MAME probe produced no output"
            }
        }
    }

    static func run(executable: String, game: String) throws -> String {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [
            "-v", "-norc",
            "-seconds_to_run", "1",
            "-video", "none", "-sound", "none",
            // The IOHID lightgun provider lists the per-gun virtual
            // devices; without it the probe would show only the SDL
            // system-pointer fake.
            "-lightgunprovider", "iohid",
            game,
        ]
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw ProbeError.failedToStart(error.localizedDescription)
        }
        // Drain before waiting: a child that fills the pipe buffer blocks
        // forever on write, and waiting first would deadlock.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            throw ProbeError.noOutput
        }
        return output
    }
}
