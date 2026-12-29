import AppKit

/// Turns the signals that ask a process to end into an orderly quit.
@MainActor
final class QuitSignals {
    private var sources: [DispatchSourceSignal] = []

    init(app: NSApplication) {
        sources = [SIGTERM, SIGINT].map { number in
            // The default action would end the process before the source fires.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [app] in MainActor.assumeIsolated { app.terminate(nil) } }
            source.resume()
            return source
        }
    }
}

extension GamePlayer {
    /// Saves and stops as the process ends.
    func stopOrFail() {
        do {
            try stop()
        } catch {
            // `terminate` always exits with 0, which would hide this.
            FileHandle.standardError.write(
                Data("OmniEmuPlayer: cannot write the save: \(error.localizedDescription)\n".utf8)
            )
            exit(EXIT_FAILURE)
        }
    }
}
