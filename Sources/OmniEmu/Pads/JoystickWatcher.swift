import Foundation

/// Reports what wheels and joysticks do, numbered as an emulator numbers
/// their inputs.
protocol JoystickWatcher: Sendable {
    /// Every joystick's state each time one changes, until the reader
    /// stops. Ends at once when they cannot be watched.
    func readings(seenBy emulator: PadEmulator, executable: String) -> AsyncStream<[JoystickReading]>
}

/// Keeps the bundled `pad-lister` running on the emulator's own SDL
/// library. Apple's Game Controller framework is no use here: it knows only
/// a few wheels, and emulators read all of them through SDL, which numbers
/// inputs by its own drivers.
struct JoystickWatcherImpl: JoystickWatcher {
    private let fs: FileSystem & SymbolicLinking
    private let helper: URL?
    private let environment: PadListerEnvironment

    init(
        fs: FileSystem & SymbolicLinking,
        helper: URL?,
        environment: PadListerEnvironment
    ) {
        self.fs = fs
        self.helper = helper
        self.environment = environment
    }

    func readings(seenBy emulator: PadEmulator, executable: String) -> AsyncStream<[JoystickReading]> {
        guard let helper, fs.isExecutableFile(atPath: helper.path),
              let library = PadFinderImpl.libraryCandidates(executable: executable, links: fs).first(where: { fs.fileExists(atPath: $0) })
        else { return AsyncStream { $0.finish() } }
        let launches = PadFinderImpl.launches(of: helper, on: library, for: emulator, in: environment, options: ["--watch"])
        return AsyncStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            let task = Task.detached {
                for arguments in launches where !Task.isCancelled {
                    // One that worked is not followed by the other type.
                    if await Self.stream(arguments, to: continuation) { break }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Whether the helper reported anything before it ended.
    private static func stream(
        _ arguments: [String], to continuation: AsyncStream<[JoystickReading]>.Continuation
    ) async -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            NSLog("OmniEmu: cannot watch joysticks: %@", error.localizedDescription)
            return false
        }
        return await withTaskCancellationHandler {
            var hasRead = false
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard let readings = JoystickReading.list(fromLine: line) else { continue }
                    hasRead = true
                    continuation.yield(readings)
                }
            } catch {
                NSLog("OmniEmu: stopped watching joysticks: %@", error.localizedDescription)
            }
            return hasRead
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
