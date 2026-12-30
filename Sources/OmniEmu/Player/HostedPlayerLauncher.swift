import Foundation

/// Runs the built-in player and shows its game in a window of OmniEmu's.
@MainActor
final class HostedPlayerLauncherImpl: ProcessLaunching {
    typealias ProcessPreparing = @MainActor (Process) -> Void

    private let windows: PlayerWindowHosting
    private let connect: @MainActor (Process) -> PlayerConnecting
    private let makeProcess: (@escaping ProcessPreparing) -> ProcessLaunching
    private lazy var process = makeProcess { [weak self] in self?.connection = self?.connect($0) }
    private var connection: PlayerConnecting?
    /// The player whose game is in a window.
    private var shownPID: Int32?

    /// - Parameter makeProcess: gets what is to be done to a process before
    ///   it runs.
    init(
        windows: PlayerWindowHosting, connect: @escaping @MainActor (Process) -> PlayerConnecting,
        makeProcess: @escaping (@escaping ProcessPreparing) -> ProcessLaunching
    ) {
        self.windows = windows
        self.connect = connect
        self.makeProcess = makeProcess
    }

    var isRunning: Bool { process.isRunning }
    var launchedPID: Int32? { process.launchedPID }

    @discardableResult
    func launch(
        executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
        onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        let started = process.launch(
            executable: executable, arguments: arguments, workingDirectory: workingDirectory,
            environment: environment, label: label,
            onTermination: { [weak self] in
                // Taken before `onTermination`, which may start the next game.
                let endedPID = self?.shownPID
                self?.shownPID = nil
                // First, so that the library is there when the game goes.
                onTermination()
                if let endedPID { self?.windows.gameEnded(pid: endedPID) }
            },
            onFailure: onFailure
        )
        if started, let connection, let launched = process.launchedPID {
            shownPID = launched
            windows.gameStarted(pid: launched, connection: connection)
        }
        connection = nil
        return started
    }

    func terminate() { process.terminate() }
}
