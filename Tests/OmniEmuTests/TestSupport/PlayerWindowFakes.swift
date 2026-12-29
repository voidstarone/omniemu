import AppKit
import PlayerControl
@testable import OmniEmu

@MainActor
final class NoPlayerWindows: PlayerWindowHosting {
    var isInCabinet = false
    var frontGamePID: Int32?
    var onFrontGameChange: (() -> Void)?
    var onLaunchFailed: ((String, String) -> Void)?
    func hostsGame(ofProcess pid: Int32) -> Bool { false }
    func gameStarted(pid: Int32, connection: PlayerConnecting) {}
    func gameEnded(pid: Int32) {}
}

@MainActor
final class RecordingScreenCovering: ScreenCovering {
    private(set) var isCovered = false
    func cover(withMenuBar: Bool) { isCovered = true }
    func uncover() { isCovered = false }
}
