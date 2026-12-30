import Foundation
import LibretroPlayerLib
import PlayerControl

/// The player at the right half of the screen, as the left one sees it.
@MainActor
protocol PlayerFollowing: AnyObject {
    /// What it has to say to OmniEmu, which only knows this player.
    var onReport: ((PlayerReport) -> Void)? { get set }
    func send(_ message: SeatMessage)
    /// Lets it save and end.
    func stop()
}

/// Runs it as a process of its own, as one process holds one core. It ends
/// when the pipe closes, so also when this process crashes.
@MainActor
final class FollowingPlayerImpl: PlayerFollowing {
    private static let timeToSave = DispatchTimeInterval.seconds(5)

    private let process = Process()
    private let pipe: MessagePipe
    private let reports = Pipe()
    private var listening: Task<Void, Never>?
    var onReport: ((PlayerReport) -> Void)?
    private let ended = DispatchSemaphore(value: 0)
    private var isStopped = false

    /// - Parameter onOutput: takes what it writes, when that is not reports.
    init(executable: URL, arguments: [String], onOutput: ((Data) -> Void)? = nil) throws {
        process.executableURL = executable
        process.arguments = arguments
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = reports
        // It may be gone or stuck; the game here goes on all the same.
        pipe = MessagePipe(input.fileHandleForWriting)
        process.terminationHandler = { [ended] _ in ended.signal() }
        try process.run()
        listening = Task { [weak self, reports] in
            if let onOutput {
                for await data in reports.fileHandleForReading.arrivals { onOutput(data) }
                return
            }
            var reader = MessageLineReader<PlayerReport>()
            for await data in reports.fileHandleForReading.arrivals {
                for report in reader.read(data) { self?.onReport?(report) }
            }
        }
    }

    /// Lines are short enough for the pipe to take each whole or not at all.
    func send(_ message: SeatMessage) {
        guard !isStopped else { return }
        pipe.write(message.data)
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        pipe.close()
        if ended.wait(timeout: .now() + Self.timeToSave) == .timedOut { process.terminate() }
    }
}

/// What the left player says, on this player's standard input.
@MainActor
struct LeadingPlayer {
    let input: FileHandle

    /// Returns when the left player has ended.
    func listen(_ onMessage: (SeatMessage) -> Void) async {
        var reader = SeatMessageReader()
        for await data in input.arrivals {
            for message in reader.read(data).joiningRuns() { onMessage(message) }
        }
    }
}
