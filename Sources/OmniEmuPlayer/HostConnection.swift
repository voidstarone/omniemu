import Foundation
import PlayerControl

/// OmniEmu, as the player sees it.
@MainActor
protocol PlayerHostReporting {
    func report(_ report: PlayerReport)
}

/// Talks to OmniEmu through standard input and output.
@MainActor
struct HostConnectionImpl: PlayerHostReporting {
    private let input: FileHandle
    /// Also for the right board of a linked game on the TV, which talks to
    /// the left one there.
    let output: FileHandle

    /// Cores print to standard output too, so that goes to `log` from now on.
    init(input: FileHandle, output: FileHandle, log: FileHandle) {
        self.input = input
        let own = dup(output.fileDescriptor)
        _ = fcntl(own, F_SETNOSIGPIPE, 1)
        dup2(log.fileDescriptor, output.fileDescriptor)
        self.output = FileHandle(fileDescriptor: own, closeOnDealloc: false)
    }

    func report(_ report: PlayerReport) {
        // Without OmniEmu the input ends too, and the player with it.
        try? output.write(contentsOf: MessageLine.data(report))
    }

    /// Returns when OmniEmu has ended.
    func listen(_ onMessage: (HostMessage) -> Void) async {
        var reader = MessageLineReader<HostMessage>()
        for await data in input.arrivals { reader.read(data).forEach(onMessage) }
    }
}
