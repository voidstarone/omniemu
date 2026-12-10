import Foundation

/// Command sent from Mamer to the gun calibration helper process.
public enum GunCalibrationCommand: Equatable, Sendable {
    /// Presents the calibration overlay on the given screen (index into
    /// NSScreen.screens).
    case start(screenIndex: Int)
    /// Closes the overlay (Esc pressed in Mamer: the helper is often not
    /// the active app, so it never receives the key itself).
    case dismiss
    case quit

    /// Notification name this command travels under.
    public var notificationName: String {
        switch self {
        case .start: return GunCalibrationNotificationNames.start
        case .dismiss: return GunCalibrationNotificationNames.dismiss
        case .quit: return GunCalibrationNotificationNames.quit
        }
    }

    /// Payload attached to the notification, parsed back by the helper.
    public var userInfo: [String: String] {
        switch self {
        case .start(let screenIndex):
            return ["screenIndex": String(screenIndex)]
        case .dismiss, .quit:
            return [:]
        }
    }
}

/// Notification names the gun calibration command channel uses.
public enum GunCalibrationNotificationNames {
    static let start = "mamer.guncalibration.start"
    static let dismiss = "mamer.guncalibration.dismiss"
    static let quit = "mamer.guncalibration.quit"
    /// Helper to Mamer: the calibration screen closed; userInfo "saved" is
    /// "1" when at least one gun stored a new calibration.
    public static let closed = "mamer.guncalibration.closed"
}

/// Helper side: tells Mamer the calibration screen closed.
public enum GunCalibrationClosedNotifier {
    public static func post(saved: Bool) {
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(GunCalibrationNotificationNames.closed), object: nil,
            userInfo: ["saved": saved ? "1" : "0"], deliverImmediately: true)
    }
}

/// Posts gun calibration commands over the distributed notification center.
public protocol GunCalibrationCommandPosting: Sendable {
    func post(_ command: GunCalibrationCommand)
}

public final class GunCalibrationNotificationPoster: GunCalibrationCommandPosting {
    public init() {}

    public func post(_ command: GunCalibrationCommand) {
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(command.notificationName),
            object: nil,
            userInfo: command.userInfo,
            deliverImmediately: true
        )
    }
}

/// Receives gun calibration commands from the distributed notification center.
public protocol GunCalibrationCommandObserving {
    func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void)
}

public final class GunCalibrationNotificationObserver: GunCalibrationCommandObserving {
    public init() {}

    public func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void) {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.start),
            object: nil,
            queue: .main
        ) { note in
            let screenIndex = Int(note.userInfo?["screenIndex"] as? String ?? "") ?? 0
            handler(.start(screenIndex: screenIndex))
        }
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.dismiss),
            object: nil,
            queue: .main
        ) { _ in handler(.dismiss) }
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.quit),
            object: nil,
            queue: .main
        ) { _ in handler(.quit) }
    }
}
