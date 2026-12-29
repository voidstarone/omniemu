import Foundation

/// What OmniEmu can ask a running OmniEmuPlayer to do. Sent as a distributed
/// notification addressed to one process; a frozen player receives it when
/// it continues.
public enum PlayerCommand: String, CaseIterable, Sendable {
    /// Writes the quick state, or goes back to it.
    case saveState
    case loadState
    case reset
    /// Writes the suspended state, then quits. The player keeps running
    /// when the state cannot be written.
    case suspend

    fileprivate static let notification = Notification.Name("com.tlee.OmniEmu.Player.command")
    fileprivate static let key = "command"

    public func send(to pid: Int32, through center: DistributedNotificationCenter) {
        center.postNotificationName(
            Self.notification,
            object: String(pid),
            userInfo: [Self.key: rawValue],
            options: .deliverImmediately
        )
    }
}

/// Receives the commands addressed to one process, on the main thread.
@MainActor
public final class PlayerCommandReceiver: NSObject {
    private let onCommand: (PlayerCommand) -> Void
    private let center: DistributedNotificationCenter

    public init(
        pid: Int32, center: DistributedNotificationCenter, onCommand: @escaping (PlayerCommand) -> Void
    ) {
        self.center = center
        self.onCommand = onCommand
        super.init()
        // Immediately: the overlay is frontmost when it sends.
        center.addObserver(
            self,
            selector: #selector(received(_:)),
            name: PlayerCommand.notification,
            object: String(pid),
            suspensionBehavior: .deliverImmediately
        )
    }

    deinit { center.removeObserver(self) }

    @objc private func received(_ notification: Notification) {
        guard let name = notification.userInfo?[PlayerCommand.key] as? String,
              let command = PlayerCommand(rawValue: name) else { return }
        onCommand(command)
    }
}
