import Foundation
import PlayerControl

/// The way to one running player and back.
@MainActor
protocol PlayerConnecting: AnyObject {
    func send(_ message: HostMessage)
    /// `onReport` may still be called once the process has ended, with what
    /// it said last.
    func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void)
}

/// Through the player's standard input and output. The player saves and
/// ends when the input closes, so also when OmniEmu crashes.
@MainActor
final class PlayerConnectionImpl: PlayerConnecting {
    private let pipe: MessagePipe
    private let reports = Pipe()

    /// To be made before the process runs.
    init(to process: Process) {
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = reports
        pipe = MessagePipe(input.fileHandleForWriting)
    }

    func send(_ message: HostMessage) { pipe.write(MessageLine.data(message)) }

    func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void) {
        Task { [reports] in
            var reader = MessageLineReader<PlayerReport>()
            for await data in reports.fileHandleForReading.arrivals {
                for report in reader.read(data) { onReport(report) }
            }
        }
    }
}
