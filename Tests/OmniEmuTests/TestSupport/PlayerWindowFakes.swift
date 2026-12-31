import AppKit
import PlayerControl
@testable import OmniEmu

@MainActor
final class NoPlayerWindows: PlayerWindowHosting {
    var isInCabinet = false
    var isOnTV = false
    var frontGamePID: Int32?
    var macViewOfTVGame: MacViewChoosing?
    var onFrontGameChange: (() -> Void)?
    var onLaunchFailed: ((String, String) -> Void)?
    var onCoins: ((Int) -> Void)?
    var onQuitAsked: (() -> Void)?
    var onOverlayPlaceChange: (() -> Void)?
    func overlayPlace(forGame pid: Int32) -> GameOverlayPlace? { nil }
    func states(ofProcess pid: Int32) -> SavedStateControlling? { nil }
    func controls(ofProcess pid: Int32) -> PlayerControlling? { nil }
    func hostsGame(ofProcess pid: Int32) -> Bool { false }
    func gameStarted(pid: Int32, connection: PlayerConnecting) {}
    func gameEnded(pid: Int32) {}
    func tellGame(_ message: HostMessage) {}
    func tell(_ message: HostMessage, toProcess pid: Int32) {}
}

@MainActor
final class RecordingScreenCovering: ScreenCovering {
    private(set) var isCovered = false
    func cover(withMenuBar: Bool) { isCovered = true }
    func uncover() { isCovered = false }
}
